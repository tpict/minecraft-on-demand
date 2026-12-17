"""Short-lived EC2 hooks for lazymc."""
import logging
import os
from pathlib import Path
import sys
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError


RUNTIME = Path(os.environ['RUNTIME_DIRECTORY'])
AWS = Config(connect_timeout=3, read_timeout=5, retries={'total_max_attempts': 3, 'mode': 'standard'})
WAIT = {'Delay': 3, 'MaxAttempts': 60}
host = boto3.resource('ec2', config=AWS).Instance(os.environ['INSTANCE_ID'])


def backend(ip=None):
    ## Keep the inode systemd bind-mounts as /etc/hosts for lazymc.
    hosts = '127.0.0.1 localhost\n::1 localhost\n'
    if ip:
        hosts += f'{ip} minecraft-backend.invalid\n'
    (RUNTIME / 'hosts').write_text(hosts)


def prepare():
    backend()
    config = Path(__file__).with_name('lazymc.toml').read_text()
    if host.state['Name'] in ('pending', 'running'):
        config = config.replace('wake_on_start = false', 'wake_on_start = true')
    (RUNTIME / 'lazymc.toml').write_text(config)


def notify(message):
    try:
        boto3.client('sns', config=AWS).publish(TopicArn=os.environ['TOPIC'], Message=message)
    except (BotoCoreError, ClientError):
        logging.exception('Notification failed')


def stop():
    ## Leave room for the final AWS request before lazymc's 180-second timeout.
    deadline = time.monotonic() + 140
    while True:
        try:
            host.stop()
            break
        except (BotoCoreError, ClientError):
            if time.monotonic() >= deadline:
                notify('Minecraft shutdown failed; check EC2 immediately')
                raise
            logging.exception('Shutdown failed; retrying')
            time.sleep(5)
    backend()
    notify('Minecraft stopping')


def start():
    if host.state['Name'] == 'stopping':
        host.wait_until_stopped(WaiterConfig=WAIT)
        host.reload()
    try:
        if host.state['Name'] == 'stopped':
            host.start()
            notify('Minecraft starting')
        host.wait_until_running(WaiterConfig=WAIT)
        for _ in range(10):
            host.reload()
            if host.public_ip_address:
                backend(host.public_ip_address)
                return
            time.sleep(3)
        raise TimeoutError('No public EC2 address')
    except Exception:
        ## A failed start command bypasses lazymc's readiness timeout.
        stop()
        raise


if __name__ == '__main__':
    {'prepare': prepare, 'start': start, 'stop': stop}[sys.argv[1]]()

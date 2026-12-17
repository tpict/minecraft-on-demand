"""Run as lazymc's child: one local process owns one EC2 session."""
import fcntl
import json
import logging
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError


AWS_ERRORS = (BotoCoreError, ClientError)
STOP = threading.Event()
INSTANCE = os.environ['INSTANCE_ID']


def client(name):
    return boto3.client(name, config=Config(connect_timeout=3, read_timeout=5,
                                            retries={'total_max_attempts': 3}))


def describe(ec2):
    result = ec2.describe_instances(InstanceIds=[INSTANCE])
    host = result['Reservations'][0]['Instances'][0]
    return host['State']['Name'], host.get('PublicIpAddress')


def prepare():
    source = Path(__file__).resolve().parent
    users = json.loads((source / 'whitelist.json').read_text())
    if not users or not all(re.fullmatch(r'[A-Za-z0-9_]{1,16}', u['name']) for u in users):
        raise ValueError('Invalid allowlist')
    for name in ('server.properties', 'whitelist.json', 'wrapper.py'):
        shutil.copyfile(source / name, name)
    config = (source / 'lazymc.toml').read_text()
    # Resume supervision if Lightsail rebooted during a running session.
    if describe(client('ec2'))[0] in ('pending', 'running'):
        config = config.replace('wake_on_start = false', 'wake_on_start = true')
    Path('lazymc.toml').write_text(config)


def ready(ip):
    # Java status handshake and request. A listening Docker port alone is not enough.
    try:
        with socket.create_connection((ip, 25565), timeout=3) as conn:
            conn.sendall(b'\x10\x00\x8a\x06\x09localhost\x63\xdd\x01\x01\x00')
            return b'{' in conn.recv(64)
    except OSError:
        return False


def notify(message):
    try:
        client('sns').publish(TopicArn=os.environ['TOPIC'], Message=message)
    except AWS_ERRORS:
        logging.exception('Notification failed')


def shutdown(ec2):
    ## Leave 30 seconds before lazymc's 180-second stop limit.
    deadline = time.monotonic() + 150
    while time.monotonic() < deadline:
        try:
            if describe(ec2)[0] in ('stopping', 'stopped', 'terminated', 'shutting-down'):
                return
            ec2.stop_instances(InstanceIds=[INSTANCE])
            notify('Minecraft stopping')
            return
        except AWS_ERRORS:
            logging.exception('Shutdown failed; retrying')
            time.sleep(5)
    notify('Minecraft shutdown failed; check EC2 immediately')
    raise RuntimeError('Unable to stop EC2')


def supervise(ec2):
    relay = address = None
    started = False
    ## Start cleanup before lazymc gives up at 600 seconds.
    deadline = time.monotonic() + 570
    try:
        while not STOP.is_set():
            if deadline and time.monotonic() >= deadline:
                logging.error('Minecraft readiness timed out')
                break
            try:
                state, ip = describe(ec2)
                ## Wait out a previous session's shutdown. Never undo a stop during this session.
                if state in ('stopping', 'stopped') and started:
                    break
                if state == 'stopped':
                    ec2.start_instances(InstanceIds=[INSTANCE])
                    started = True
                    notify('Minecraft starting')
                elif state in ('pending', 'running'):
                    started = True
                elif state != 'stopping':
                    raise RuntimeError(f'Unexpected EC2 state: {state}')
                if state != 'running':
                    ip = None
            except AWS_ERRORS:
                logging.exception('EC2 wake/discovery failed; retrying')
                STOP.wait(10)
                continue
            ## EC2 can assign a different public IP each time the host starts.
            if relay and (ip != address or relay.poll() is not None):
                relay.terminate()
                relay.wait()
                relay = None
                deadline = time.monotonic() + 570
            if ip and not relay and ready(ip):
                address = ip
                relay = subprocess.Popen([
                    'socat', 'TCP4-LISTEN:25566,bind=127.0.0.1,reuseaddr,fork',
                    f'TCP4:{ip}:25565,connect-timeout=5',
                ])
                deadline = None
            STOP.wait(30 if relay else 3)
    finally:
        ## A failed startup still costs money until EC2 stops.
        shutdown(ec2)
        if relay:
            relay.terminate()
            relay.wait()


def run():
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    ## Simultaneous logins must not start two processes that can each stop the host.
    with open('session.lock', 'w') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        supervise(client('ec2'))


if __name__ == '__main__':
    if sys.argv[1] == 'prepare':
        prepare(*sys.argv[2:])
    elif sys.argv[1] == 'run':
        run()

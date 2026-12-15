"""Run as lazymc's child: one local process owns one ECS service session."""
import json
import logging
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError


AWS_ERRORS = (BotoCoreError, ClientError)
STOP = threading.Event()
CLUSTER = os.environ['CLUSTER']
SERVICE = os.environ['SERVICE']


def client(name):
    return boto3.client(name, config=Config(connect_timeout=3, read_timeout=5,
                                            retries={'total_max_attempts': 3}))


def desired(ecs):
    return ecs.describe_services(cluster=CLUSTER, services=[SERVICE])['services'][0]['desiredCount']


def prepare():
    source = Path(__file__).resolve().parent
    users = json.loads((source / 'whitelist.json').read_text())
    if not users or not all(re.fullmatch(r'[A-Za-z0-9_]{1,16}', u['name']) for u in users):
        raise ValueError('Invalid allowlist')
    for name in ('server.properties', 'whitelist.json', 'wrapper.py'):
        shutil.copyfile(source / name, name)
    config = (source / 'lazymc.toml').read_text()
    # Resume supervision if Lightsail rebooted during a running session.
    if desired(client('ecs')):
        config = config.replace('wake_on_start = false', 'wake_on_start = true')
    Path('lazymc.toml').write_text(config)


def task_ip(ecs, ec2):
    arns = ecs.list_tasks(cluster=CLUSTER, serviceName=SERVICE)['taskArns']
    if not arns:
        return None
    for task in ecs.describe_tasks(cluster=CLUSTER, tasks=arns)['tasks']:
        if task['lastStatus'] != 'RUNNING' or task['desiredStatus'] != 'RUNNING':
            continue
        for attachment in task['attachments']:
            for detail in attachment['details']:
                if detail['name'] == 'networkInterfaceId':
                    result = ec2.describe_network_interfaces(NetworkInterfaceIds=[detail['value']])
                    return result['NetworkInterfaces'][0].get('Association', {}).get('PublicIp')
    return None


def scale(ecs, count):
    ecs.update_service(cluster=CLUSTER, service=SERVICE, desiredCount=count)
    try:
        message = 'Minecraft starting' if count else 'Minecraft stopping'
        client('sns').publish(TopicArn=os.environ['TOPIC'], Message=message)
    except AWS_ERRORS:
        logging.exception('Notification failed')


def run():
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    ecs, ec2 = client('ecs'), client('ec2')
    relay = address = None
    try:
        if not desired(ecs):
            scale(ecs, 1)
        while not STOP.is_set():
            try:
                if not desired(ecs):
                    break
                ip = task_ip(ecs, ec2)
            except AWS_ERRORS:
                logging.exception('Task discovery failed; retrying')
                STOP.wait(10)
                continue
            if relay and (ip != address or relay.poll() is not None):
                relay.terminate()
                relay.wait()
                relay = None
            if ip and not relay:
                address = ip
                relay = subprocess.Popen([
                    'socat', 'TCP4-LISTEN:25566,bind=127.0.0.1,reuseaddr,fork',
                    f'TCP4:{ip}:25565,connect-timeout=5',
                ])
            STOP.wait(30 if ip else 5)
    finally:
        if relay:
            relay.terminate()
            relay.wait()
        for attempt in range(4):
            try:
                scale(ecs, 0)
                break
            except AWS_ERRORS:
                if attempt == 3:
                    raise
                logging.exception('Shutdown failed; retrying')
                time.sleep(5)


if __name__ == '__main__':
    if sys.argv[1] == 'prepare':
        prepare(*sys.argv[2:])
    elif sys.argv[1] == 'run':
        run()

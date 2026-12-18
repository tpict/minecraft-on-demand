"""Notify administrators about a pending MCXboxBroadcast device login."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.parse import quote


CACHE = Path('/var/lib/geyser/extensions/mcxboxbroadcast/cache.json')
PROMPT = re.compile(
    r'\[mcxboxbroadcast\] \[Auth\] To sign in, use a web browser to open the page '
    r'https://www\.microsoft\.com/link and enter the code ([A-Z0-9-]{6,16}) to authenticate\.$')


def current_prompt():
    invocation = subprocess.check_output(
        ['systemctl', 'show', 'geyser.service', '-p', 'InvocationID', '--value'], text=True).strip()
    if not invocation:
        return None
    entries = subprocess.check_output([
        'journalctl', '-b', '-q', '-o', 'json', '--since=-10min', '-r',
        '_SYSTEMD_UNIT=geyser.service', '_SYSTEMD_INVOCATION_ID=' + invocation,
    ], text=True)
    for line in entries.splitlines():
        entry = json.loads(line)
        message = entry.get('MESSAGE', '')
        # journalctl encodes messages containing ANSI escapes as byte arrays.
        if isinstance(message, list):
            message = bytes(message).decode(errors='replace')
        if not isinstance(message, str):
            continue
        match = PROMPT.search(re.sub(r'\x1b\[[0-9;]*m', '', message).strip())
        if match:
            issued = int(entry['__REALTIME_TIMESTAMP']) / 1_000_000
            if CACHE.exists() and CACHE.stat().st_mtime >= issued:
                return None
            return entry['__CURSOR'], match[1], issued + 600
    return None


def notify(topic, parameter, stamp, sns, ssm, prompt):
    if not prompt or prompt[2] <= time.time():
        if stamp.exists():
            try:
                ssm.delete_parameter(Name=parameter)
            except ssm.exceptions.ParameterNotFound:
                pass
            stamp.unlink()
        return

    cursor, code, expires = prompt
    if stamp.exists() and stamp.read_text() == cursor:
        return
    # SNS silently drops publications while the first subscription is pending.
    attrs = sns.get_topic_attributes(TopicArn=topic)['Attributes']
    if not int(attrs['SubscriptionsConfirmed']):
        return

    # Expiration also cleans up if the proxy is replaced during authentication.
    deadline = datetime.fromtimestamp(expires, timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z')
    policy = {'Type': 'Expiration', 'Version': '1.0', 'Attributes': {'Timestamp': deadline}}
    ssm.put_parameter(Name=parameter, Type='SecureString', Value=code, Overwrite=True,
                      Tier='Advanced', Policies=json.dumps([policy]))
    region = topic.split(':')[3]
    url = (f'https://{region}.console.aws.amazon.com/systems-manager/parameters/'
           f'{quote(parameter, safe="")}/description?region={region}')
    sns.publish(TopicArn=topic, Subject='Minecraft: Xbox sign-in required', Message=(
        f'MCXboxBroadcast needs a Microsoft sign-in. Open Parameter Store in {region} '
        f'and reveal the value of {parameter} before {deadline}:\n{url}\n\n'
        'Enter the code at https://www.microsoft.com/link using the dedicated Xbox account.'))
    stamp.write_text(cursor)


if __name__ == '__main__':
    import boto3

    stamp = Path(os.environ['STATE_DIRECTORY']) / 'sent'
    prompt = current_prompt()
    if prompt or stamp.exists():
        notify(sys.argv[1], sys.argv[2], stamp, boto3.client('sns'), boto3.client('ssm'), prompt)

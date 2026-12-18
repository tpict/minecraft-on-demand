"""Resolve gamertags at plan time without rounding 64-bit Xbox IDs."""
import json
import subprocess
import sys
from tempfile import NamedTemporaryFile
from urllib.parse import quote
from uuid import UUID

name = sys.argv[1]
url = 'https://api.geysermc.org/v2/xbox/xuid/' + quote(name, safe='')
try:
    # curl can rewind a file on retry, but concatenates responses on stdout.
    with NamedTemporaryFile() as response:
        status = subprocess.check_output([
            'curl', '-sS', '--max-time', '15', '--retry', '2',
            '-o', response.name, '-w', '%{http_code}', url
        ])
        body = response.read()
    if status != b'200':
        try:
            message = json.loads(body).get('message', '')
        except (ValueError, AttributeError):
            message = ''
        raise ValueError('HTTP {}'.format(status.decode()) + (': ' + message if message else ''))
    raw = json.loads(body)['xuid']
    if not str(raw).isdigit() or not 0 < int(raw) < 2**64:
        raise ValueError('Invalid Xbox ID')
    xuid = int(raw)
except (OSError, subprocess.CalledProcessError, ValueError, KeyError, TypeError) as error:
    sys.exit('GeyserMC lookup failed for {!r}: {}. Check the gamertag or replace '
             'its allowed_bedrock_players entry with "{}=<16-digit hexadecimal XUID>".'
             .format(name, error, name))
print(json.dumps({'uuid': str(UUID(int=xuid))}))

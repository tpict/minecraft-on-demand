"""Container smoke test: real lazymc + wrapper, simulated AWS, live Java server."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import tempfile
import tomllib


release = tomllib.loads(Path(__file__).with_name("pack.toml").read_text())["versions"]
number = int(os.environ["MINECRAFT_PROTOCOL"])
assert 128 <= number < 16384, "Expected a two-byte Java protocol VarInt"
locked_protocol = bytes([(number & 127) | 128, number >> 7])


def frame(data):
    return bytes([len(data)]) + data


def request(login=None, protocol=locked_protocol, transfer=False, reconnect=False):
    handshake = b'\x00' + protocol + b'\x09localhost\x63\xdd'
    msg = frame(handshake + b'\x01') + frame(b'\x00') if login is None else (
        frame(handshake + (b'\x03' if reconnect else b'\x02')) + frame(b'\x00' + frame(login) + bytes(16)))
    with socket.create_connection(('127.0.0.1', 25565), timeout=4) as conn:
        conn.sendall(msg)
        if reconnect:
            # The encryption request's frame length spans multiple VarInt bytes.
            with conn.makefile('rb') as stream:
                while ord(stream.read(1)) & 0x80:
                    pass
                return stream.read(1)
        if not transfer:
            return conn.recv(4096)
        conn.settimeout(25)
        with conn.makefile('rb') as stream:
            # These login/configuration packets all have single-byte lengths.
            def packet():
                return stream.read(ord(stream.read(1)))

            # 26.4 login_finished: profile UUID, name, no properties, session UUID, flags.
            finished = packet()
            profile_end = 17 + len(frame(login)) + 1
            assert finished[0] == 2 and finished[17:profile_end] == frame(login) + b'\x00'
            if protocol == b'\x89\x06':  # Geyser's 26.3 has no connection options byte
                assert len(finished[profile_end:]) == 16
            else:
                assert len(finished[profile_end:]) == 17 and finished[-1] == 0
            conn.sendall(frame(b'\x03'))  # Login acknowledged
            while True:
                data = packet()
                if data[0] != 4:
                    return data
                conn.sendall(frame(data))  # Keep alive


def wait_for(predicate):
    for _ in range(60):
        try:
            if predicate():
                return
        except ConnectionRefusedError:
            pass
        time.sleep(0.25)
    raise AssertionError('Timed out waiting for proxy')


counts = Path('counts')


class FakeAWS:
    def describe_instances(self, InstanceIds):
        assert InstanceIds == ['test']
        state = Path('state').read_text()
        if state == 'pending':
            Path('state').write_text('running')
        elif state == 'stopping':
            Path('state').write_text('stopped')
        host: dict[str, object] = {'State': {'Name': state}}
        if state == 'running':
            host['PublicIpAddress'] = socket.gethostbyname('mod-test-mc')
        return {'Reservations': [{'Instances': [host]}]}

    def start_instances(self, InstanceIds):
        assert InstanceIds == ['test'] and Path('state').read_text() == 'stopped'
        Path('state').write_text('pending')
        with counts.open('a') as f:
            f.write('1')

    def stop_instances(self, InstanceIds):
        assert InstanceIds == ['test']
        Path('state').write_text('stopping')
        with counts.open('a') as f:
            f.write('0')

if __name__ == '__main__':
    if not Path('/.dockerenv').exists():
        raise RuntimeError('Run the smoke test inside Docker')
    if not sys.argv[1:]:
        runtime = tempfile.TemporaryDirectory()
        os.environ.update(RUNTIME_DIRECTORY=runtime.name, INSTANCE_ID='test', AWS_DEFAULT_REGION='us-east-1',
                          AWS_ACCESS_KEY_ID='test', AWS_SECRET_ACCESS_KEY='test')
    import wrapper
    # Exercise boto3's real resource and waiters, substituting only the API calls.
    aws = FakeAWS()
    ec2 = wrapper.host.meta.client
    ec2.describe_instances = aws.describe_instances
    ec2.start_instances = aws.start_instances
    ec2.stop_instances = aws.stop_instances
    wrapper.notify = print
    if sys.argv[1:]:
        {'start': wrapper.start, 'stop': wrapper.stop}[sys.argv[1]]()
        sys.exit()

    config = Path('lazymc.toml.tftpl').read_text().replace('wrapper.py', 'smoke.py')
    config = config.replace('/opt/lazymc', str(Path.cwd()))
    config = config.replace('${idle}', '6').replace('${minimum}', '1')
    config = config.replace('${jsonencode(version)}', json.dumps(release["minecraft"])).replace('${protocol}', str(number))
    config = config.replace('${jsonencode(target)}', '"mc.example.org:25565"')
    config = config.replace('%{ if server_name != null ~}', '').replace('%{ endif ~}', '')
    config = config.replace('${jsonencode("${server_name}', '"Test Server').replace('")}', '"')
    Path('lazymc.toml').write_text(config)
    Path('server.properties').write_text('white-list=true')
    Path('whitelist.json').write_text('[{"name":"Notch"}]')
    # Emulate the service's private hosts mount in the disposable container.
    hosts = wrapper.RUNTIME / 'hosts'
    hosts.symlink_to('/etc/hosts')
    counts.touch()
    Path('state').write_text('running')
    wrapper.prepare()
    assert 'wake_on_start = true' in (wrapper.RUNTIME / 'lazymc.toml').read_text()
    Path('state').write_text('stopped')
    wrapper.host.reload()
    wrapper.prepare()
    proxy = subprocess.Popen(['/usr/local/bin/lazymc', 'start'], cwd=wrapper.RUNTIME)
    try:
        wait_for(lambda: b'Sleeping' in request())
        assert b'white-listed' in request(b'Stranger')
        assert not counts.read_text()
        Path('state').write_text('stopping')
        with ThreadPoolExecutor(3) as pool:
            modern = pool.submit(request, b'Notch', transfer=True)
            geyser = pool.submit(request, b'Notch', protocol=b'\x89\x06', transfer=True)
            patch = pool.submit(request, b'Notch', protocol=b'\x8b\x06', transfer=True)  # 26.4.1
            assert b'starting' in request(b'Notch', protocol=b'\xfd\x05')  # 765
            assert modern.result() == b'\x0c' + frame(b'mc.example.org') + b'\xdd\xc7\x01'
            assert geyser.result() == modern.result()
            assert patch.result() == modern.result()
        wait_for(lambda: b'TestBackend' in request())
        # Online-mode Java responds to a transferred login with an encryption request.
        assert request(b'Notch', reconnect=True) == b'\x01'
        assert counts.read_text() == '1'
        wait_for(lambda: counts.read_text() == '10')
        wait_for(lambda: b'Sleeping' in request())
        assert 'minecraft-backend' not in hosts.read_text()
        print('PASS: sleeping ping, rejection, concurrent wake, transfer, kick, forwarding, idle shutdown')
    finally:
        proxy.terminate()
        proxy.wait(timeout=10)

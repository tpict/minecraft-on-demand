"""Container smoke test: real lazymc + wrapper + socat, simulated AWS, live Java server."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import socket
import shutil
import subprocess
import sys
import time
import tempfile


def request(login=None):
    def frame(data):
        return bytes([len(data)]) + data

    handshake = b'\x00\x8a\x06\x09localhost\x63\xdd'  # Java 26.4 protocol 778
    msg = frame(handshake + b'\x01') + frame(b'\x00') if login is None else (
        frame(handshake + b'\x02') + frame(b'\x00' + frame(login) + bytes(16)))
    with socket.create_connection(('127.0.0.1', 25565), timeout=4) as conn:
        conn.sendall(msg)
        return conn.recv(4096)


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
        host = {'State': {'Name': state}}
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

    def publish(self, **kwargs):
        pass


if __name__ == '__main__':
    if sys.argv[1:]:
        import wrapper
        wrapper.client = lambda name: FakeAWS()
        wrapper.run()
        sys.exit()

    os.environ.update(INSTANCE_ID='test', TOPIC='test')
    source = Path.cwd()
    config = Path('lazymc.toml.tftpl').read_text().replace('wrapper.py', 'smoke.py')
    config = config.replace('${idle}', '6').replace('${minimum}', '1')
    config = config.replace('${jsonencode(version)}', '"26.4"').replace('${protocol}', '778')
    Path('lazymc.toml').write_text(config)
    Path('server.properties').write_text('white-list=true')
    Path('whitelist.json').write_text('[{"name":"Notch"}]')
    import wrapper
    wrapper.client = lambda name: FakeAWS()
    runtime = tempfile.TemporaryDirectory()
    os.chdir(runtime.name)
    counts.touch()
    Path('state').write_text('running')
    wrapper.prepare()
    assert 'wake_on_start = true' in Path('lazymc.toml').read_text()
    Path('state').write_text('stopped')
    wrapper.prepare()
    shutil.copyfile(source / 'smoke.py', 'smoke.py')
    proxy = subprocess.Popen(['/usr/local/bin/lazymc', 'start'])
    try:
        wait_for(lambda: b'sleeping' in request())
        assert b'white-listed' in request(b'Stranger')
        assert not counts.read_text()
        Path('state').write_text('stopping')
        with ThreadPoolExecutor(2) as pool:
            assert all(b'starting' in response for response in pool.map(request, [b'Notch'] * 2))
        wait_for(lambda: b'TestBackend' in request())
        assert counts.read_text() == '1'
        wait_for(lambda: counts.read_text() == '10')
        wait_for(lambda: b'sleeping' in request())
        print('PASS: sleeping ping, rejection, concurrent wake, live forwarding, idle shutdown')
    finally:
        proxy.terminate()
        proxy.wait(timeout=10)

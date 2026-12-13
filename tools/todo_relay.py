"""Socket-activated relay. No credentials, DNS lookup or caller-provided target."""
import ipaddress
import os
from pathlib import Path
import stat
import sys

sys.path.insert(0, '/usr/local/libexec')
from todo_transport import destination


def start():
    if len(sys.argv) != 1 or os.getenv('LISTEN_PID') != str(os.getpid()) or os.getenv('LISTEN_FDS') != '1':
        raise ValueError()
    host, _ = destination()
    pin = Path('/etc/appweval-todo.hosts')
    info = pin.lstat()
    if (not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022
            or info.st_size > 512):
        raise ValueError()
    address, name = pin.read_text(encoding='ascii').split()
    ip = ipaddress.ip_address(address)
    if name != host or '%' in address or ip.is_unspecified or ip.is_multicast:
        raise ValueError()
    target = f'[{ip}]:443' if ip.version == 6 else f'{ip}:443'
    proxy = '/usr/lib/systemd/systemd-socket-proxyd'
    os.execv(proxy, [proxy, '--connections-max=4', '--exit-idle-time=30s', target])


if __name__ == '__main__':
    try:
        start()
    except Exception:
        sys.exit(2)

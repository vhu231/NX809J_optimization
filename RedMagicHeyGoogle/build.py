"""Build the public, offline KernelSU installer with no Google or vendor binaries."""
from hashlib import sha256
from pathlib import Path
import re
from stat import S_IFREG
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent
DIST = ROOT / 'dist/RedMagic-HeyGoogle-NX809J-1.1.0-KSU.zip'
BOOT = ('post-fs-data.sh', 'boot-completed.sh')
SOURCES = ('module.prop', 'customize.sh', 'pins.sh', 'voice-policy.awk',
           'prepare.sh', 'verify-view.sh', *BOOT)
PROFILES = ('36:20261020.085611', '37:20261215.171119')
PINS = ('APPS_SHA', 'STOCK_SHA', 'VOICE_SHA', 'USER_SHA', 'DENSITY_SHA', 'FEATURE_SHA', 'ML_SHA')


def require(value, message):
    if not value:
        raise ValueError(message)


def collect():
    data = {}
    for name in SOURCES:
        file = ROOT / 'module' / name
        require(file.is_file() and not file.is_symlink(), f'Unexpected source {name}')
        body = file.read_bytes().replace(b'\r\n', b'\n')
        require(body.endswith(b'\n') and len(body) < 32768, f'Invalid source {name}')
        require(not any(bad in body for bad in (b'\0', b'\r', b'\xef\xbb\xbf')), name)
        require(not name.endswith('.sh') or body.startswith(b'#!/system/bin/sh\n'), name)
        data[name] = body
    require(data['module.prop'].startswith(b'id=rm_gsa_voice\n'), 'Unexpected module ID')
    require(b'\nversion=1.1.0\nversionCode=3\n' in data['module.prop'], 'Unexpected version')
    pins = data['pins.sh'].decode('ascii')
    require(re.search(r'^EA_SHA=[0-9a-f]{64}$', pins, re.M), 'Invalid EA hash pin')
    profiles = re.findall(r'^ +([0-9:.]+)\)\n(.*?)^ +;;$', pins, re.M | re.S)
    require(tuple(p[0] for p in profiles) == PROFILES, 'Invalid firmware matrix')
    for profile, block in profiles:
        keys = re.findall(r'^ +([A-Z]+_SHA)=[0-9a-f]{64}$', block, re.M)
        require(tuple(keys) == PINS, 'Invalid hash pins for ' + profile)
    data['skip_mount'] = b''
    return data


def build():
    data = collect()
    DIST.parent.mkdir(exist_ok=True)
    temp = DIST.with_suffix('.zip.partial')
    with ZipFile(temp, 'w') as out:
        for name, body in data.items():
            entry = ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (S_IFREG | (0o755 if name in BOOT else 0o644)) << 16
            out.writestr(entry, body, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(temp) as check:
        require(check.testzip() is None and check.namelist() == list(data), 'Module structure changed')
        for name, body in data.items():
            require(check.read(name) == body, 'Failed verification: '+name)
    temp.replace(DIST)
    digest = sha256(DIST.read_bytes()).hexdigest()
    DIST.with_suffix('.zip.sha256').write_text(f'{digest}  {DIST.name}\n', encoding='ascii', newline='\n')
    print(DIST.name, DIST.stat().st_size, 'bytes', digest)


if __name__ == '__main__':
    build()

"""Collect process-start measurements and resolved declaration evidence."""
import gzip
import hashlib
import json
from pathlib import Path
import statistics
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUT = HERE / 'evidence'
OUT.mkdir(exist_ok=True)
VERSIONS = {
    '1.7.0': ROOT / 'native/check_only/target/release/monty-check-only',
    '1.6.0': ROOT / 'native/check_only/comparison16/target/release/monty-check-only',
}


def invoke(args):
    start = time.perf_counter()
    result = subprocess.run([str(x) for x in args], capture_output=True, text=True, cwd=ROOT, timeout=30)
    duration = (time.perf_counter() - start) * 1000
    if result.returncode not in (0, 1):
        raise RuntimeError(result.stderr + result.stdout)
    return duration, result


metrics = {'host': 'macos-arm64', 'clock': 'perf_counter', 'unit': 'milliseconds',
           'method': 'Fresh process per sample; filesystem caches remain warm. No cold-machine claim.', 'workers': {}}
for version, binary in VERSIONS.items():
    data = binary.read_bytes()
    for fixture in (HERE / 'fixtures').glob('*.pyi'):
        if fixture.name == 'broken.pyi':
            continue
        _, result = invoke([binary, 'signatures', fixture.relative_to(ROOT)])
        output = json.loads(result.stdout)
        assert output['checker_version'] == version
        (OUT / f'{fixture.stem}-{version}.json').write_text(json.dumps(output, indent=2) + '\n')
    samples = [invoke([binary, 'signatures', 'experiments/1016-pyi-signatures/fixtures/surface.pyi'])[0] for _ in range(20)]
    metrics['workers'][version] = {'bytes': len(data), 'gzip_bytes': len(gzip.compress(data, mtime=0)),
        'sha256': hashlib.sha256(data).hexdigest(), 'samples': samples,
        'min': min(samples), 'median': statistics.median(samples), 'max': max(samples)}

# The installer executable comes from a clean package copy, without Rust or Python dependencies.
installer = Path('/tmp/1016-clean-installer')
with tempfile.TemporaryDirectory(prefix='1016-measure-') as tmp:
    command = [installer, '--manifest', ROOT / 'native/check_only/assets.json', '--cache', tmp,
               '--', 'signatures', 'experiments/1016-pyi-signatures/fixtures/surface.pyi']
    first, result = invoke(command)
    assert 'installed' in result.stderr
    samples = [invoke(command)[0] for _ in range(20)]
    metrics['installer'] = {'bytes': installer.stat().st_size, 'first_empty_cache': first,
        'cached_samples': samples, 'cached_median': statistics.median(samples),
        'method': 'AOT launcher, local prebuilt, sha256 and pin checks included; no HTTP measurement.'}
(OUT / 'metrics.json').write_text(json.dumps(metrics, indent=2) + '\n')
print(json.dumps(metrics, indent=2))

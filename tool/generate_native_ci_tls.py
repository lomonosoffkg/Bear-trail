"""Generate disposable TLS material for the native integration test only."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: generate_native_ci_tls.py OUTPUT.json")
    output = Path(sys.argv[1])
    with tempfile.TemporaryDirectory(prefix="beartrail-ci-tls-") as directory:
        root = Path(directory)
        config = root / "openssl.cnf"
        config.write_text(
            "[req]\n"
            "distinguished_name = dn\n"
            "prompt = no\n"
            "x509_extensions = extensions\n"
            "[dn]\n"
            "CN = 127.0.0.1\n"
            "[extensions]\n"
            "subjectAltName = IP:127.0.0.1\n"
            "basicConstraints = critical,CA:TRUE\n"
            "keyUsage = critical,digitalSignature,keyEncipherment,keyCertSign\n",
            encoding="ascii",
        )
        cert, key = root / "cert.pem", root / "key.pem"
        subprocess.run(
            [
                "openssl", "req", "-x509", "-newkey", "rsa:2048",
                "-nodes", "-days", "1", "-config", str(config),
                "-keyout", str(key), "-out", str(cert),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        values = {
            "BEAR_CI_TLS_CERT": base64.b64encode(cert.read_bytes()).decode("ascii"),
            "BEAR_CI_TLS_KEY": base64.b64encode(key.read_bytes()).decode("ascii"),
        }
        # Never commit the generated key or place it in an uploaded artifact.
        fd = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="ascii") as stream:
            json.dump(values, stream)


if __name__ == "__main__":
    main()

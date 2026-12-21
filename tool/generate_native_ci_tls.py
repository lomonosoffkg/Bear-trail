"""Generate disposable TLS material for the native integration test only."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def openssl(*args):
    subprocess.run(
        ["openssl", *map(str, args)],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def redact(path):
    values = json.loads(path.read_text(encoding="ascii"))
    needles = []
    for name, value in values.items():
        needles.extend((value, base64.b64encode(f"{name}={value}".encode()).decode()))
    for line in sys.stdin:
        for needle in needles:
            line = line.replace(needle, "[CI_TLS_REDACTED]")
        print(line, end="", flush=True)


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--redact":
        redact(Path(sys.argv[2]))
        return
    if len(sys.argv) != 2:
        raise SystemExit("usage: generate_native_ci_tls.py [--redact] OUTPUT.json")
    output = Path(sys.argv[1])
    with tempfile.TemporaryDirectory(prefix="beartrail-ci-tls-") as directory:
        root = Path(directory)
        config = root / "openssl.cnf"
        config.write_text(
            "[req]\n"
            "distinguished_name = dn\n"
            "prompt = no\n"
            "[dn]\n"
            "CN = BearTrail disposable CI root\n"
            "[root]\n"
            "basicConstraints = critical,CA:TRUE,pathlen:0\n"
            "keyUsage = critical,keyCertSign,cRLSign\n"
            "subjectKeyIdentifier = hash\n"
            "[server]\n"
            "basicConstraints = critical,CA:FALSE\n"
            "keyUsage = critical,digitalSignature,keyEncipherment\n"
            "extendedKeyUsage = serverAuth\n"
            "subjectAltName = IP:127.0.0.1\n"
            "subjectKeyIdentifier = hash\n"
            "authorityKeyIdentifier = keyid,issuer\n",
            encoding="ascii",
        )
        ca, ca_key = root / "ca.pem", root / "ca-key.pem"
        cert, key, csr = root / "cert.pem", root / "key.pem", root / "server.csr"
        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256",
                "-days", "1", "-config", config, "-extensions", "root",
                "-keyout", ca_key, "-out", ca)
        openssl("req", "-new", "-newkey", "rsa:2048", "-nodes", "-sha256",
                "-config", config, "-subj", "/CN=127.0.0.1", "-keyout", key,
                "-out", csr)
        openssl("x509", "-req", "-in", csr, "-CA", ca, "-CAkey", ca_key,
                "-CAcreateserial", "-days", "1", "-sha256", "-extfile", config,
                "-extensions", "server", "-out", cert)
        openssl("verify", "-purpose", "sslserver", "-CAfile", ca, cert)
        values = {
            "BEAR_CI_TLS_CA": base64.b64encode(ca.read_bytes()).decode("ascii"),
            "BEAR_CI_TLS_CERT": base64.b64encode(cert.read_bytes()).decode("ascii"),
            "BEAR_CI_TLS_KEY": base64.b64encode(key.read_bytes()).decode("ascii"),
        }
        # The CA signing key never leaves the temporary directory. The leaf
        # key is disposable, debug-only and must not enter logs or artifacts.
        fd = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="ascii") as stream:
            json.dump(values, stream)


if __name__ == "__main__":
    main()

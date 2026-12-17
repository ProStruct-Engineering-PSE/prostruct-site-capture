#!/usr/bin/env python3
"""Put the test server's address (env SC_DEV_SERVER_URL) into ios/project.yml before XcodeGen runs.

Debug builds only read it (AppDependencies.builtInDevServerURL); the Release app ignores it. Standard library only.
Usage: SC_DEV_SERVER_URL=https://test.example/v1 set_dev_server.py ios/project.yml
"""
import os
import re
import sys

LINE = re.compile(r'^(\s*SC_DEV_SERVER_URL:) ""\s*$', re.M)


def with_url(text: str, url: str) -> str:
    url = url.strip()
    if not re.fullmatch(r"https?://[A-Za-z0-9.\-]+(:\d{1,5})?(/[A-Za-z0-9._~/\-]*)?", url):
        raise SystemExit("SC_DEV_SERVER_URL must be a plain http(s) address, like https://test.example/v1")
    if len(LINE.findall(text)) != 1:
        raise SystemExit("project.yml: expected exactly one empty SC_DEV_SERVER_URL line")
    return LINE.sub(lambda m: f'{m.group(1)} "{url}"', text)


if __name__ == "__main__":
    path = sys.argv[1]
    with open(path, encoding="utf-8") as f:
        new = with_url(f.read(), os.environ.get("SC_DEV_SERVER_URL", ""))
    with open(path, "w", encoding="utf-8") as f:
        f.write(new)
    print("Test server address set.")

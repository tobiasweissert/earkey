#!/usr/bin/env python3
"""Report aggregate public EarKey ZIP download requests; no visitor tracking."""
import argparse
import json
import os
from urllib.error import HTTPError
from urllib.request import Request, urlopen


def download_counts(repo="tobiasweissert/earkey-downloads"):
    rows = []
    page = 1
    while True:
        req = Request(f"https://api.github.com/repos/{repo}/releases?per_page=100&page={page}",
                      headers={"Accept": "application/vnd.github+json", "User-Agent": "EarKey-download-count"})
        if os.environ.get("GH_TOKEN"):
            req.add_header("Authorization", "Bearer " + os.environ["GH_TOKEN"])
        with urlopen(req, timeout=30) as response:
            releases = json.load(response)
        for release in releases:
            if release.get("draft"):
                continue
            for asset in release.get("assets", []):
                if asset["name"].endswith(".zip"):
                    rows.append({"version": release["tag_name"], "file": asset["name"],
                                 "downloads": asset["download_count"]})
        if len(releases) < 100:
            break
        page += 1
    return {"metric": "download requests, not unique users or installations",
            "total": sum(row["downloads"] for row in rows), "assets": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default="tobiasweissert/earkey-downloads")
    args = parser.parse_args()
    if len(args.repo.split("/")) != 2 or any(not x or not all(c.isalnum() or c in "-_." for c in x) for x in args.repo.split("/")):
        parser.error("repo must have the form owner/name")
    try:
        print(json.dumps(download_counts(args.repo), indent=2))
    except HTTPError as exc:
        parser.exit(1, f"Could not read releases (HTTP {exc.code}); check repository visibility or API limits.\n")


if __name__ == "__main__":
    main()

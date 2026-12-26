#!/usr/bin/env python3
"""
Plugin oficial de writePolicy (JSONL stdin/stdout) para o relay curado DaoStream (strfry).

Regras aplicadas:
- Aceita kinds do domínio DaoStream (35001 obra, 35002 capítulo, 35003 review,
  35004 tema comunitário) e NIPs essenciais (0, 3, 5, 6, 7, 16, 21, 22, 1059,
  1111, 1984, 1985, 9735, 10000, 10002, 10003, 10050, 10063, 30003, 30023,
  30078).
- Valida contrato `daostream.theme.v1` em eventos kind 35004 (exigindo tag `d`,
  `schema`, `title` e URL `https://` pública caso inclua `wallpaper`/`image`).
- Valida eventos de vídeo NIP-71 (kinds 21 e 22), exigindo `title` e `imeta`
  com URL `https://` pública (além de validar `thumb`/`image` públicos).
- Para kind 1 (notas curtas), exige hashtag de domínio (manhua/manhwa/manga/webtoon/murim/daostream)
  ou referência `a` para obra `35001:` — eliminando ruído/spam global.
- Bloqueia eventos futuros (> +15 min), payloads excessivos, pubkeys banidas
  (`blocked_pubkeys.txt`) e coordenadas sob takedown DMCA (`blocked_coords.txt`).
"""

import ipaddress
import json
import os
import sys
import time
from pathlib import Path
from urllib.parse import urlparse

BASE_DIR = Path(__file__).resolve().parent
MAX_FUTURE_DRIFT_SECONDS = 900
MAX_CONTENT_LEN = 100_000
MAX_TAGS = 500

ALLOWED_KINDS = {
    0,      # NIP-01/24 Metadata
    3,      # NIP-02 Follow list
    5,      # NIP-09 Deletion
    6,      # NIP-18 Repost
    7,      # NIP-25 Reaction
    16,     # NIP-18 Generic repost
    21,     # NIP-71 Video (horizontal / review)
    22,     # NIP-71 Short video (vertical / Reels)
    1018,   # NIP-88 Poll response (vote)
    1059,   # NIP-59 Gift Wrap (NIP-17 DMs)
    1068,   # NIP-88 Poll
    1111,   # NIP-22 Comments
    1984,   # NIP-56 Reports
    1985,   # NIP-32 Labels
    9735,   # NIP-57 Zap receipts
    10000,  # NIP-51 Mute list (pubkeys + muted words)
    10002,  # NIP-65 Relay list
    10003,  # NIP-51 Post Bookmark list
    10050,  # NIP-17 DM relay list
    10063,  # BUD-03 Blossom server list
    30003,  # NIP-51 Bookmark sets (Reading lists)
    30023,  # NIP-23 Long-form reviews/articles
    30078,  # NIP-78 Encrypted reading progress
    35001,  # DaoStream Work
    35002,  # DaoStream Chapter
    35003,  # DaoStream Review
    35004,  # DaoStream Community Theme (Theme Factory)
}

KIND_THEME = 35004
VIDEO_KINDS = {21, 22}

DOMAIN_HASHTAGS = {
    "manhua",
    "manhwa",
    "manga",
    "webtoon",
    "murim",
    "xianxia",
    "cultivation",
    "daostream",
    "anime",
    "amv",
    "review",
}


def _is_public_https_url(url: str) -> bool:
    try:
        parsed = urlparse(url)
    except ValueError:
        return False
    if parsed.scheme != "https" or not parsed.hostname:
        return False
    host = parsed.hostname.lower().strip(".")
    if host in {"localhost", "localhost.localdomain"} or host.endswith(".local"):
        return False
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        return "." in host
    return not (
        ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_multicast
        or ip.is_reserved
        or ip.is_unspecified
    )


def _first_tag(tags: list, name: str) -> str:
    for tag in tags:
        if isinstance(tag, list) and len(tag) >= 2 and tag[0] == name:
            return str(tag[1]).strip()
    return ""


def _validate_theme_event(tags: list) -> str | None:
    if not _first_tag(tags, "d"):
        return "blocked: missing d tag on kind 35004"
    if _first_tag(tags, "schema") != "daostream.theme.v1":
        return "blocked: invalid schema tag on kind 35004 (expected daostream.theme.v1)"
    if not _first_tag(tags, "title"):
        return "blocked: missing title tag on kind 35004"
    for url_tag in ("wallpaper", "image"):
        val = _first_tag(tags, url_tag)
        if val and not _is_public_https_url(val):
            return f"blocked: {url_tag} tag on kind 35004 must be a public https:// URL"
    return None


def _validate_video_event(tags: list) -> str | None:
    if not _first_tag(tags, "title"):
        return "blocked: missing title tag on NIP-71 video event"

    thumb = _first_tag(tags, "thumb")
    if thumb and not _is_public_https_url(thumb):
        return "blocked: thumb tag on NIP-71 video must be a public https:// URL"

    has_valid_video_url = False
    for tag in tags:
        if not isinstance(tag, list) or len(tag) < 2 or tag[0] != "imeta":
            continue
        for entry in tag[1:]:
            if not isinstance(entry, str):
                continue
            parts = entry.strip().split(" ", 1)
            if len(parts) != 2:
                continue
            k, v = parts[0].strip().lower(), parts[1].strip()
            if k == "url":
                if not _is_public_https_url(v):
                    return "blocked: imeta url on NIP-71 video must be a public https:// URL"
                has_valid_video_url = True
            elif k in ("image", "fallback"):
                if v and not _is_public_https_url(v):
                    return f"blocked: imeta {k} on NIP-71 video must be a public https:// URL"

    if not has_valid_video_url:
        return "blocked: NIP-71 video event requires an imeta tag with a public https:// url"
    return None


def load_blocklist(filename: str) -> set[str]:
    path = BASE_DIR / filename
    if not path.exists():
        return set()
    entries: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        cleaned = line.strip().lower()
        if cleaned and not cleaned.startswith("#"):
            entries.add(cleaned)
    return entries


def evaluate_event(
    event: dict,
    *,
    now_sec: int | None = None,
    blocked_pubkeys: set[str] | None = None,
    blocked_coords: set[str] | None = None,
) -> tuple[str, str]:
    now = int(time.time()) if now_sec is None else now_sec
    pub_block = blocked_pubkeys if blocked_pubkeys is not None else set()
    coord_block = blocked_coords if blocked_coords is not None else set()

    pubkey = str(event.get("pubkey", "")).lower()
    kind = event.get("kind")
    created_at = event.get("created_at", 0)
    content = event.get("content", "")
    tags = event.get("tags", [])

    if pubkey in pub_block:
        return ("reject", "blocked: pubkey banned by relay policy")

    if not isinstance(kind, int):
        return ("reject", "invalid: missing integer kind")

    if isinstance(created_at, int) and created_at > now + MAX_FUTURE_DRIFT_SECONDS:
        return ("reject", "invalid: created_at too far in the future")

    if not isinstance(content, str) or len(content) > MAX_CONTENT_LEN:
        return ("reject", "invalid: content exceeds max size")

    if not isinstance(tags, list) or len(tags) > MAX_TAGS:
        return ("reject", "invalid: tag count exceeds limit")

    # Verifica DMCA / takedown por coordenada addressable (`kind:pubkey:d` ou tag `a`)
    if 30000 <= kind < 40000:
        d_tag = next(
            (str(t[1]).strip() for t in tags if isinstance(t, list) and len(t) >= 2 and t[0] == "d"),
            "",
        )
        coord = f"{kind}:{pubkey}:{d_tag}".lower()
        if coord in coord_block:
            return ("reject", "blocked: content removed via takedown policy")

    for tag in tags:
        if isinstance(tag, list) and len(tag) >= 2 and tag[0] == "a":
            if str(tag[1]).strip().lower() in coord_block:
                return ("reject", "blocked: referenced content removed via takedown policy")

    if kind == KIND_THEME:
        err = _validate_theme_event(tags)
        if err:
            return ("reject", err)
        return ("accept", "")

    if kind in VIDEO_KINDS:
        err = _validate_video_event(tags)
        if err:
            return ("reject", err)
        return ("accept", "")

    if kind in ALLOWED_KINDS:
        return ("accept", "")

    if kind == 1:
        for tag in tags:
            if not isinstance(tag, list) or len(tag) < 2:
                continue
            key, val = tag[0], str(tag[1]).strip().lower()
            if key == "t" and val in DOMAIN_HASHTAGS:
                return ("accept", "")
            if key == "a" and val.startswith("35001:"):
                return ("accept", "")
        return ("reject", "blocked: kind 1 must include a DaoStream/manga hashtag or work reference")

    return ("reject", f"blocked: kind {kind} not accepted by DaoStream relay")


def main() -> None:
    blocked_pubkeys = load_blocklist("blocked_pubkeys.txt")
    blocked_coords = load_blocklist("blocked_coords.txt")

    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            continue

        if req.get("type") != "new":
            continue

        event = req.get("event", {})
        event_id = event.get("id", "")
        action, msg = evaluate_event(
            event,
            blocked_pubkeys=blocked_pubkeys,
            blocked_coords=blocked_coords,
        )
        resp = {"id": event_id, "action": action}
        if msg:
            resp["msg"] = msg
        sys.stdout.write(json.dumps(resp) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()

"""Parsing for the Dreame message inbox."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any


def _text(contents: Any, language: str) -> str:
    if not isinstance(contents, dict):
        return ""
    base = language.split("-")[0]
    for key in (language, base, "en"):
        if contents.get(key):
            return str(contents[key]).strip()
    return next((str(value).strip() for value in contents.values() if value), "")


def _sent_at(value: Any) -> str | None:
    """The server sends UTC without saying so."""
    try:
        parsed = datetime.strptime(str(value), "%Y-%m-%d %H:%M:%S")
    except ValueError:
        return None
    return parsed.replace(tzinfo=timezone.utc).isoformat()


def parse_messages(body: Any, language: str) -> list[dict[str, Any]]:
    """Return messages newest first, or raise ValueError for a failed response."""
    if not isinstance(body, dict) or body.get("code") != 0:
        raise ValueError("the server rejected the request")
    data = body.get("data")
    content = data.get("content") if isinstance(data, dict) else None
    if not isinstance(content, list):
        raise ValueError("the response has no message list")
    messages = []
    for record in content:
        if not isinstance(record, dict) or not record.get("messageId"):
            continue
        source = record.get("source")
        source = source if isinstance(source, dict) else {}
        messages.append(
            {
                "id": str(record["messageId"]),
                "text": _text(record.get("localizationContents"), language),
                "type": record.get("type"),
                "sent_at": _sent_at(record.get("sendTime")),
                **{
                    key: str(source.get(key) or "0")
                    for key in ("siid", "piid", "eiid", "value")
                },
            }
        )
    return messages

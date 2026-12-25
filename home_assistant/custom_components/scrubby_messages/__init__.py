"""Publish the Dreame app's own notification inbox to Home Assistant.

The dreame_vacuum integration derives its events from robot properties, so it
can only report conditions it knows about. This component reads the inbox the
official app shows, using the session dreame_vacuum already holds, and exposes
the latest messages as a state. A state, unlike an event, can still be read by
a client that was offline when the message arrived.
"""

from __future__ import annotations

import logging
from datetime import timedelta
from typing import Any

import requests

from homeassistant.const import EVENT_HOMEASSISTANT_STOP
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import config_validation as cv, entity_registry as er
from homeassistant.helpers.event import async_track_time_interval
from homeassistant.helpers.typing import ConfigType

from .messages import parse_messages

_LOGGER = logging.getLogger(__name__)

DOMAIN = "scrubby_messages"
DREAME_DOMAIN = "dreame_vacuum"
EVENT_UPDATED = f"{DOMAIN}_updated"
POLL_INTERVAL = timedelta(seconds=30)
FAILURES_BEFORE_WARNING = 10
CONFIG_SCHEMA = cv.empty_config_schema(DOMAIN)


class InboxError(Exception):
    """The inbox could not be read."""


def _fetch(cloud: Any, language: str) -> list[dict[str, Any]]:
    """Read one robot's inbox. Runs in the executor."""
    strings = cloud._strings
    if not strings or not cloud._key:
        raise InboxError("the Dreame session is not signed in")
    headers = {
        "Accept": "*/*",
        "Accept-Language": "en-US;q=0.8",
        strings[47]: strings[3],
        strings[49]: strings[5],
        strings[50]: cloud._ti or strings[6],
        strings[51]: strings[52],
        strings[46]: cloud._key,
    }
    if cloud._country == "cn":
        headers[strings[48]] = strings[4]
    try:
        response = requests.get(
            f"{cloud.get_api_url()}/dreame-messaging/user/device-messages/v2",
            headers=headers,
            # The server returns at most 10 messages and ignores later pages.
            params={"did": str(cloud.device_id), "pageNum": 1, "pageSize": 10},
            timeout=15,
        )
        if response.status_code == 401:
            # Any call through the integration renews its own expired token.
            cloud.get_devices()
            raise InboxError("the Dreame token expired")
        response.raise_for_status()
        return parse_messages(response.json(), language)
    except (requests.RequestException, ValueError) as err:
        # Request errors can include the URL, which contains the device ID.
        raise InboxError(type(err).__name__) from err


async def async_setup(hass: HomeAssistant, config: ConfigType) -> bool:
    """Start polling."""
    failures: dict[str, int] = {}
    published: dict[str, list[dict[str, Any]]] = {}
    polling = False

    async def poll_entry(entry_id: str, coordinator: Any) -> None:
        device = getattr(coordinator, "_device", None)
        cloud = getattr(getattr(device, "_protocol", None), "cloud", None)
        if cloud is None or not cloud.dreame_cloud:
            return
        vacuum_id = next(
            (
                entity.entity_id
                for entity in er.async_entries_for_config_entry(
                    er.async_get(hass), entry_id
                )
                if entity.domain == "vacuum"
            ),
            None,
        )
        if vacuum_id is None:
            return
        try:
            messages = await hass.async_add_executor_job(
                _fetch, cloud, hass.config.language
            )
        except InboxError as err:
            failures[entry_id] = failures.get(entry_id, 0) + 1
            if failures[entry_id] == FAILURES_BEFORE_WARNING:
                _LOGGER.warning("Could not read Dreame messages: %s", err)
            return
        if failures.pop(entry_id, 0) >= FAILURES_BEFORE_WARNING:
            _LOGGER.warning("Reading Dreame messages again")
        if published.get(entry_id) == messages:
            return
        published[entry_id] = messages
        data = {"vacuum_entity_id": vacuum_id, "messages": messages}
        hass.states.async_set(
            f"{DOMAIN}.{vacuum_id.partition('.')[2]}",
            messages[0]["id"] if messages else "none",
            data,
        )
        hass.bus.async_fire(EVENT_UPDATED, data)

    async def poll(_now: Any = None) -> None:
        nonlocal polling
        if polling:
            return
        polling = True
        try:
            for entry_id, coordinator in list(hass.data.get(DREAME_DOMAIN, {}).items()):
                try:
                    await poll_entry(entry_id, coordinator)
                except Exception:  # A dreame_vacuum update may move internals.
                    failures[entry_id] = failures.get(entry_id, 0) + 1
                    if failures[entry_id] == 1:
                        _LOGGER.exception("Unexpected error reading Dreame messages")
        finally:
            polling = False

    stop_polling = async_track_time_interval(hass, poll, POLL_INTERVAL)

    @callback
    def stop(_event: Any) -> None:
        stop_polling()

    hass.bus.async_listen_once(EVENT_HOMEASSISTANT_STOP, stop)
    return True

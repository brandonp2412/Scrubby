# Scrubby Messages for Home Assistant

Scrubby gets its robot notifications from the
[dreame_vacuum](https://github.com/Tasshack/dreame-vacuum) integration, which
only reports conditions it recognises. This optional component also passes on
every message in the Dreame app's own inbox, including ones sent while your
phone was offline.

It needs `dreame_vacuum` signed in with a Dreame account, and reuses that
session.

1. Copy `custom_components/scrubby_messages` into your Home Assistant
   `custom_components` folder.
2. Add `scrubby_messages:` to `configuration.yaml`.
3. Restart Home Assistant.

Scrubby finds it automatically.

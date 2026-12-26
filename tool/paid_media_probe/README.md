# TDLib paid media experiment

This is a standalone Telegram Test DC experiment for macOS. Keep the patch out
of the production manifest. It changes SendMediaQuery for the entire test
process. Never load the resulting library in a regular client.

From the project root, with the existing TDLib checkout in .tdlib-build/td,
the app's local API configuration, Ninja, CMake, OpenSSL, ffmpeg and cupsfilter:

```sh
python3 tool/paid_media_probe/build.py
python3 -u tool/paid_media_probe/probe.py
```

The script uses Telegram's public test number convention and a temporary TDLib
database. It creates a new private channel, checks that it has one member,
sets the destination for the patch, and requests deletion in a finally block.
It never requests a payment form or submits a payment. Only generated test data
belongs here. Test accounts can be accessed by other developers.

The patch wraps the original InputMedia immediately before messages.sendMedia.
It rejects a sender-side Stars charge. The price is one Star for the viewer.
For the two caption controls, the patch replaces a placeholder document with
an empty vector or a vector containing inputMediaEmpty. Neither represents
a native text payload. The final mixed album uses TDLib's normal paid API.

Read the PROBE lines from stderr together with CASE and read from stdout.
A queued message or upload is insufficient. Look for a paid server response,
the returned media attributes, and the sender's TDLib representation.
getMessage may read from cache. An unsupported paid item may also be reported
as paidMediaUnsupported. Never infer subscriber access or production support
from the test DC result.

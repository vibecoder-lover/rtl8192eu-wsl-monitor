#!/usr/bin/env python3
"""Backport niko3x/rtl8xxxu-dkms (written for Linux 7.x) to the Linux 6.18 API.

Fixes in src/core.c:
  - struct ieee80211_mgmt action union moved under mgmt->u.action.u.*
  - IEEE80211_MIN_ACTION_SIZE() takes no argument
  - kmalloc_obj()/kzalloc_obj() require a GFP flags argument

Usage: patch_core.py /path/to/rtl8xxxu-dkms
Idempotent: running it on an already patched tree is a no-op.
"""
import os
import sys

REPLACEMENTS = [
    ("rx_urb = kmalloc_obj(struct rtl8xxxu_rx_urb);",
     "rx_urb = kmalloc_obj(struct rtl8xxxu_rx_urb, GFP_KERNEL);"),
    ("tx_urb = kmalloc_obj(struct rtl8xxxu_tx_urb);",
     "tx_urb = kmalloc_obj(struct rtl8xxxu_tx_urb, GFP_KERNEL);"),
    ("priv->usb_buf = kzalloc_obj(*priv->usb_buf);",
     "priv->usb_buf = kzalloc_obj(*priv->usb_buf, GFP_KERNEL);"),
    ("if (skb_len < IEEE80211_MIN_ACTION_SIZE(action_code))\n\t\treturn;\n\n\tswitch (mgmt->u.action.action_code) {",
     "if (skb_len < IEEE80211_MIN_ACTION_SIZE + 1)\n\t\treturn;\n\n\tswitch (mgmt->u.action.u.addba_resp.action_code) {"),
    ("if (skb_len < IEEE80211_MIN_ACTION_SIZE(addba_resp))",
     "if (skb_len < IEEE80211_MIN_ACTION_SIZE + sizeof(mgmt->u.action.u.addba_resp))"),
    ("if (skb_len < IEEE80211_MIN_ACTION_SIZE(addba_req))",
     "if (skb_len < IEEE80211_MIN_ACTION_SIZE + sizeof(mgmt->u.action.u.addba_req))"),
    ("mgmt->u.action.addba_resp.",
     "mgmt->u.action.u.addba_resp."),
    ("mgmt->u.action.addba_req.",
     "mgmt->u.action.u.addba_req."),
    ("dev_info(dev, \"action frame %02x\\n\",\n\t\t\t mgmt->u.action.action_code);",
     "dev_info(dev, \"action frame %02x\\n\",\n\t\t\t mgmt->u.action.u.addba_resp.action_code);"),
]


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: patch_core.py <rtl8xxxu-dkms dir>")
    path = os.path.join(sys.argv[1], "src", "core.c")
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    original = text

    for old, new in REPLACEMENTS:
        if new in text and old not in text:
            continue  # already applied
        if old not in text:
            sys.exit(f"error: expected snippet not found in {path}: {old[:70]!r}")
        text = text.replace(old, new)

    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
    print("core.c: already patched" if text == original else "core.c: patched for Linux 6.18")


if __name__ == "__main__":
    main()

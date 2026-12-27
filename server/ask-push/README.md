# ask-push — «إشعار على الموبايل» for «كلود بيسألك»

A small sender beside the server's question watcher. No package, no paid service: it calls the browsers' own push services only
(Google, Mozilla, Apple, Microsoft). What it does and what it never prints is at the top of `ask-push.mjs`.

**Nothing here is installed by a merge or a release.** Each line needs the owner's own word for that line:

1. **Database:** migration `20261227120000_claude_ask_push` (after its live dry-run). Everybody stays off.
2. **Key pair:** `node ask-push.mjs --new-key ~/.config/swnw/secrets/ask-push.json` on the server. It refuses to write over a file, the file is readable
   by its own user only, and it prints the public key. The private key is never copied anywhere else.
   Then `select modreq.push_set_key('<public key>')`. Another key later = every phone subscribes again when the dashboard is next opened on it.
3. **Script:** `ask-push.mjs` to `~/claude-work/ask-push/`, the two units to `~/.config/systemd/user/`, then the timer is enabled.
   Check the path of Node (18 or newer) and of the SQL command first (`ASK_PUSH_SQL`: one SQL text in, JSON rows out, as the database owner).
4. **One account first:** `select modreq.push_allow('<admin id>', true)`. He then opens the dashboard on his phone and presses «فعّل الإشعارات».
5. **Everybody, later:** `select modreq.push_everyone(true)`.

To stop: disable the timer, or `select modreq.push_everyone(false)` and `push_allow(…, false)`. Questions and answers are not affected.

What was sent (counts and codes, no content): `select code, count(*) from modreq.push_sends group by 1`. 201 = taken by the push service, 404 / 410 = the
device was removed, 401 / 403 = the key in the file and `modreq.push_config` differ, 0 = no answer, null = the script stopped in the middle.

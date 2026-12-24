# Room server

Passes messages between the host and the guests of an online match. One file, Python
3.9 or newer, nothing to install. What it is for and how to host it:
[roadmap/multiplayer](../../roadmap/multiplayer/README.md#hosting-the-room-server).

```bash
python3 tools/relay/relay.py                  # this machine only, ws://127.0.0.1:8377
python3 tools/relay/relay.py --bind 0.0.0.0   # everybody on the network
python3 tools/relay/test_relay.py             # its tests
docker build -t mineattack-relay tools/relay && docker run -p 8377:8377 mineattack-relay
```

`PORT`, `BIND` and `TRUST_PROXY=1` (take callers' addresses from the reverse proxy) can
be set in the environment. The messages are described at the top of `relay.py`.

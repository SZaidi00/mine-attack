#!/usr/bin/env python3
"""MineAttack room server ("relay").

People behind home routers cannot reach each other directly, but everybody can
reach a server. So host and players all connect here; the host gets a room key,
the others type it, and this program passes their messages along. It knows
nothing about the game: it never looks inside a message.

Needs Python 3.9 or newer and nothing else.

    python3 tools/relay/relay.py                 # this machine only, port 8377
    python3 tools/relay/relay.py --bind 0.0.0.0  # also reachable from outside

It speaks plain ws://. For the internet put it behind something that adds
TLS (wss://); every host in roadmap/multiplayer/README.md does that by itself.

Text messages are for the relay (JSON), binary ones are for the players: their
first byte says who gets it (0 = every guest, 1 = the host, n = guest n) and
arrives as the number of whoever sent it.

    guest/host -> relay
      {"t":"host","game":G}                     open a room
      {"t":"host","game":G,"key":K,"token":T}   the host is back after a drop
      {"t":"join","game":G,"key":K[,"token":T]} enter one (token: a former guest)
      {"t":"lock","on":bool}    host: from now on only former guests get in
      {"t":"kick","id":n}       host: remove a guest for good
    relay -> guest/host
      {"t":"room","key":K,"id":1,"token":T,"back":bool}
      {"t":"joined","key":K,"id":n,"token":T,"back":bool}
      {"t":"error","code":C}    no_room | full | locked | version | busy | bad
      {"t":"peer","id":n,"back":bool} {"t":"gone","id":n,"left":bool}   to the host
      {"t":"host_lost"} {"t":"host_back"} {"t":"closed"}                to guests
"""
import argparse
import asyncio
import base64
import hashlib
import json
import os
import secrets
import time

VERSION = 1
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no I, O, 0, 1
KEY_LENGTH = 5
MAX_GUESTS = 3
MAX_ROOMS = 500
MAX_CONNECTIONS = 2000
MAX_MESSAGE = 1 << 20           # bytes; a whole match state is far below
MAX_BACKLOG = 8 << 20           # bytes waiting for a slow receiver before it is cut off
MAX_BYTES_PER_SEC = 2 << 20     # one connection, averaged over a few seconds
HOST_GRACE = 60.0               # seconds a room outlives its host's connection
IDLE_TIMEOUT = 25.0             # seconds without any sign of life
PING_EVERY = 8.0
HANDSHAKE_TIMEOUT = 10.0
FAILED_JOINS = 12               # wrong keys per address...
FAILED_WINDOW = 60.0            # ...in this many seconds
GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class Gone(Exception):
    """The connection ended or broke the rules."""


class Peer:
    """One WebSocket connection."""

    def __init__(self, reader, writer, address):
        self.reader, self.writer, self.address = reader, writer, address
        self.room = None
        self.id = 0
        self.seen = time.monotonic()
        self.left = False       # said goodbye rather than dropped
        self.budget = float(MAX_BYTES_PER_SEC * 4)
        self.budget_at = self.seen

    def send(self, opcode, payload):
        if self.writer.is_closing():
            return
        if self.writer.transport.get_write_buffer_size() > MAX_BACKLOG:
            self.writer.transport.abort()
            return
        size = len(payload)
        head = bytearray([0x80 | opcode])
        if size < 126:
            head.append(size)
        elif size < 65536:
            head.append(126)
            head += size.to_bytes(2, "big")
        else:
            head.append(127)
            head += size.to_bytes(8, "big")
        self.writer.write(bytes(head) + payload)

    def tell(self, **message):
        self.send(1, json.dumps(message, separators=(",", ":")).encode())

    async def receive(self):
        """The next whole message as (opcode, bytes); answers pings itself."""
        kind, parts, total = 0, [], 0
        while True:
            head = await self.reader.readexactly(2)
            final, opcode, size = head[0] & 0x80, head[0] & 0x0F, head[1] & 0x7F
            if head[0] & 0x70 or not head[1] & 0x80:
                raise Gone  # unknown extension, or a client that does not mask
            if size == 126:
                size = int.from_bytes(await self.reader.readexactly(2), "big")
            elif size == 127:
                size = int.from_bytes(await self.reader.readexactly(8), "big")
            total += size
            if total > MAX_MESSAGE or (opcode >= 8 and (size > 125 or not final)):
                raise Gone
            mask = await self.reader.readexactly(4)
            data = unmask(await self.reader.readexactly(size), mask)
            self.spend(size + 16)
            self.seen = time.monotonic()
            if opcode == 8:
                self.left = True
                self.send(8, data[:2])
                raise Gone
            if opcode == 9:
                self.send(10, data)
                total -= size
                continue
            if opcode == 10:
                total -= size
                continue
            if opcode:
                kind, parts, total = opcode, [], size
            elif not kind:
                raise Gone
            parts.append(data)
            if final:
                return kind, b"".join(parts)

    def spend(self, size):
        now = time.monotonic()
        full = MAX_BYTES_PER_SEC * 4
        self.budget = min(full, self.budget + (now - self.budget_at) * MAX_BYTES_PER_SEC) - size
        self.budget_at = now
        if self.budget < 0:
            raise Gone


def unmask(data, mask):
    if not data:
        return data
    size = len(data)
    key = (mask * (size // 4 + 1))[:size]
    return (int.from_bytes(data, "little") ^ int.from_bytes(key, "little")).to_bytes(size, "little")


class Room:
    def __init__(self, key, game, host):
        self.key, self.game, self.host = key, game, host
        self.host_token = secrets.token_hex(8)
        self.guests = {}        # id -> Peer or None (dropped, may come back)
        self.tokens = {}        # token -> id
        self.locked = False
        self.closer = None      # the timer running while the host is away


class Relay:
    def __init__(self, trust_proxy=False, host_grace=HOST_GRACE, log=print):
        self.rooms = {}
        self.connections = 0
        self.failures = {}      # address -> times of wrong keys
        self.trust_proxy = trust_proxy
        self.host_grace = host_grace
        self.log = log

    # --- One connection ---

    async def serve(self, reader, writer):
        peer = None
        self.connections += 1
        try:
            address = await asyncio.wait_for(self.handshake(reader, writer), HANDSHAKE_TIMEOUT)
            if address is None:
                return
            peer = Peer(reader, writer, address)
            watcher = asyncio.create_task(self.watch(peer))
            try:
                while True:
                    kind, data = await peer.receive()
                    if kind == 2:
                        self.pass_on(peer, data)
                    else:
                        self.obey(peer, data)
                    await writer.drain()
            finally:
                watcher.cancel()
        except (Gone, asyncio.IncompleteReadError, asyncio.TimeoutError, asyncio.LimitOverrunError,
                ConnectionError, OSError, ValueError):
            pass
        finally:
            self.connections -= 1
            if peer is not None and peer.room is not None:
                self.drop(peer)
            writer.close()

    async def handshake(self, reader, writer):
        """Upgrades to WebSocket; the caller's address, or None (plain HTTP)."""
        head = await reader.readuntil(b"\r\n\r\n")
        lines = head.decode("latin-1").split("\r\n")
        fields = {}
        for line in lines[1:]:
            name, _, value = line.partition(":")
            fields[name.strip().lower()] = value.strip()
        key = fields.get("sec-websocket-key")
        if fields.get("upgrade", "").lower() != "websocket" or not key:
            body = f"MineAttack relay {VERSION}: {len(self.rooms)} rooms\n".encode()
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n"
                         b"Content-Length: %d\r\n\r\n" % len(body) + body)
            await writer.drain()
            return None
        if self.connections > MAX_CONNECTIONS:
            writer.write(b"HTTP/1.1 503 Busy\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
            return None
        accept = base64.b64encode(hashlib.sha1(key.encode() + GUID).digest())
        writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                     b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        address = (writer.get_extra_info("peername") or ("?",))[0]
        if self.trust_proxy and fields.get("fly-client-ip"):
            address = fields["fly-client-ip"]
        elif self.trust_proxy and fields.get("x-forwarded-for"):
            # The last entry is the one our own proxy added; earlier ones are
            # whatever the caller claimed.
            address = fields["x-forwarded-for"].split(",")[-1].strip()
        return address

    async def watch(self, peer):
        """Pings, and cuts off connections that went silent."""
        while True:
            await asyncio.sleep(PING_EVERY)
            if time.monotonic() - peer.seen > IDLE_TIMEOUT:
                peer.writer.transport.abort()
                return
            peer.send(9, b"")

    # --- Messages between players ---

    def pass_on(self, peer, data):
        room = peer.room
        if room is None or not data:
            return
        target, message = data[0], bytes([peer.id]) + data[1:]
        if peer is not room.host:
            if room.host is not None:
                room.host.send(2, message)  # guests only ever talk to the host
        elif target == 0:
            for guest in room.guests.values():
                if guest is not None:
                    guest.send(2, message)
        elif room.guests.get(target) is not None:
            room.guests[target].send(2, message)

    # --- Messages for the relay ---

    def obey(self, peer, data):
        try:
            message = json.loads(data)
            what = message["t"]
        except (ValueError, KeyError, TypeError):
            raise Gone
        room = peer.room
        if what == "host" and room is None:
            self.open_room(peer, message)
        elif what == "join" and room is None:
            self.join(peer, message)
        elif room is not None and peer is room.host:
            if what == "lock":
                room.locked = bool(message.get("on"))
                if not room.locked:
                    self.forget_absent(room)
            elif what == "kick":
                self.remove(room, message.get("id"))

    def open_room(self, peer, message):
        game, key = str(message.get("game", "")), str(message.get("key", "")).upper()
        if key:
            room = self.rooms.get(key)
            if room is None or not secrets.compare_digest(room.host_token, str(message.get("token", ""))):
                peer.tell(t="error", code="no_room")
                return
            if room.host is not None:  # the old connection has not noticed yet
                old, room.host = room.host, None
                old.room = None
                old.writer.transport.abort()
            if room.closer is not None:
                room.closer.cancel()
                room.closer = None
            room.host, peer.room, peer.id = peer, room, 1
            peer.tell(t="room", key=key, id=1, token=room.host_token, back=True)
            for number, guest in room.guests.items():
                if guest is None:
                    peer.tell(t="gone", id=number, left=False)
                else:
                    guest.tell(t="host_back")
                    peer.tell(t="peer", id=number, back=True)
            return
        if len(self.rooms) >= MAX_ROOMS:
            peer.tell(t="error", code="busy")
            return
        while not key or key in self.rooms:
            key = "".join(secrets.choice(ALPHABET) for _ in range(KEY_LENGTH))
        room = Room(key, game, peer)
        self.rooms[key] = room
        peer.room, peer.id = room, 1
        peer.tell(t="room", key=key, id=1, token=room.host_token, back=False)
        self.log(f"room {key} opened ({len(self.rooms)} open)")

    def join(self, peer, message):
        now = time.monotonic()
        failures = [t for t in self.failures.get(peer.address, []) if now - t < FAILED_WINDOW]
        if len(failures) >= FAILED_JOINS:
            peer.tell(t="error", code="busy")
            return
        room = self.rooms.get(str(message.get("key", "")).upper())
        if room is None:
            if len(self.failures) > 10000:
                self.failures.clear()
            self.failures[peer.address] = failures + [now]
            peer.tell(t="error", code="no_room")
            return
        if room.game != str(message.get("game", "")):
            peer.tell(t="error", code="version")
            return
        token = str(message.get("token", ""))
        number = room.tokens.get(token)
        back = number is not None
        if back:
            old = room.guests.get(number)
            if old is not None:
                old.room = None
                old.writer.transport.abort()
        elif room.locked:
            peer.tell(t="error", code="locked")
            return
        else:
            number = next((n for n in range(2, 2 + MAX_GUESTS) if n not in room.guests), None)
            if number is None:
                peer.tell(t="error", code="full")
                return
            token = secrets.token_hex(8)
            room.tokens[token] = number
        room.guests[number] = peer
        peer.room, peer.id = room, number
        peer.tell(t="joined", key=room.key, id=number, token=token, back=back)
        if room.host is not None:
            room.host.tell(t="peer", id=number, back=back)
        else:
            peer.tell(t="host_lost")

    # --- Leaving ---

    def drop(self, peer):
        room, peer.room = peer.room, None
        if peer is room.host:
            room.host = None
            if peer.left:
                self.close(room)
                return
            for guest in room.guests.values():
                if guest is not None:
                    guest.tell(t="host_lost")
            room.closer = asyncio.get_running_loop().call_later(self.host_grace, self.close, room)
        elif room.guests.get(peer.id) is peer:
            if room.locked and not peer.left:
                room.guests[peer.id] = None  # may come back with its token
            else:
                self.forget(room, peer.id)
            if room.host is not None:
                room.host.tell(t="gone", id=peer.id, left=peer.left)

    def forget(self, room, number):
        room.guests.pop(number, None)
        room.tokens = {t: n for t, n in room.tokens.items() if n != number}

    def forget_absent(self, room):
        for number in [n for n, guest in room.guests.items() if guest is None]:
            self.forget(room, number)

    def remove(self, room, number):
        guest = room.guests.get(number)
        self.forget(room, number)
        if guest is not None:
            guest.room = None
            guest.tell(t="closed")
            guest.send(8, b"")

    def close(self, room):
        if self.rooms.get(room.key) is not room:
            return
        del self.rooms[room.key]
        if room.closer is not None:
            room.closer.cancel()
        for guest in room.guests.values():
            if guest is not None:
                guest.room = None
                guest.tell(t="closed")
        if room.host is not None:
            room.host.room = None
        self.log(f"room {room.key} closed ({len(self.rooms)} open)")


async def main():
    options = argparse.ArgumentParser(description="MineAttack room server")
    options.add_argument("--bind", default=os.environ.get("BIND", "127.0.0.1"),
                         help="address to listen on; 0.0.0.0 for everybody (default: this machine only)")
    options.add_argument("--port", type=int, default=int(os.environ.get("PORT", "8377")))
    options.add_argument("--trust-proxy", action="store_true", default=os.environ.get("TRUST_PROXY") == "1",
                         help="behind a reverse proxy: take the caller's address from X-Forwarded-For")
    options.add_argument("--host-grace", type=float, default=HOST_GRACE,
                         help="seconds a room outlives a lost host (default: %(default)s)")
    options = options.parse_args()
    relay = Relay(options.trust_proxy, options.host_grace, lambda text: print(text, flush=True))
    server = await asyncio.start_server(relay.serve, options.bind, options.port, limit=1 << 16)
    print(f"MineAttack relay on ws://{options.bind}:{options.port}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass

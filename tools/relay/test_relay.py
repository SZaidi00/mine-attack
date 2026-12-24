#!/usr/bin/env python3
"""Checks the relay over real sockets: python3 tools/relay/test_relay.py"""
import asyncio
import base64
import json
import os
import unittest

import relay as R

GAME = "test/1"


class Client:
    """A minimal WebSocket client."""

    async def open(self, port):
        self.reader, self.writer = await asyncio.open_connection("127.0.0.1", port)
        key = base64.b64encode(os.urandom(16)).decode()
        self.writer.write(f"GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                          f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode())
        await self.reader.readuntil(b"\r\n\r\n")
        return self

    def frame(self, opcode, data, final=True):
        size, mask = len(data), os.urandom(4)
        head = bytes([(0x80 if final else 0) | opcode])
        if size < 126:
            head += bytes([0x80 | size])
        elif size < 65536:
            head += bytes([0x80 | 126]) + size.to_bytes(2, "big")
        else:
            head += bytes([0x80 | 127]) + size.to_bytes(8, "big")
        self.writer.write(head + mask + R.unmask(data, mask))

    def say(self, **message):
        self.frame(1, json.dumps(message).encode())

    def binary(self, data):
        self.frame(2, data)

    async def get(self, timeout=2.0):
        while True:
            head = await asyncio.wait_for(self.reader.readexactly(2), timeout)
            size = head[1] & 0x7F
            if size == 126:
                size = int.from_bytes(await self.reader.readexactly(2), "big")
            elif size == 127:
                size = int.from_bytes(await self.reader.readexactly(8), "big")
            data = await self.reader.readexactly(size)
            opcode = head[0] & 0x0F
            if opcode == 1:
                return json.loads(data)
            if opcode == 2:
                return data
            if opcode == 8:
                return None

    def cut(self):
        self.writer.transport.abort()

    def leave(self):
        self.frame(8, b"")


class RelayTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.relay = R.Relay(host_grace=0.3, log=lambda _text: None)
        self.server = await asyncio.start_server(self.relay.serve, "127.0.0.1", 0)
        self.port = self.server.sockets[0].getsockname()[1]
        self.clients = []

    async def asyncTearDown(self):
        for client in self.clients:
            client.cut()
        self.server.close()

    async def connect(self):
        client = await Client().open(self.port)
        self.clients.append(client)
        return client

    async def host(self):
        client = await self.connect()
        client.say(t="host", game=GAME)
        return client, await client.get()

    async def join(self, key, **more):
        client = await self.connect()
        client.say(t="join", game=GAME, key=key, **more)
        return client, await client.get()

    async def test_room_of_four_and_messages(self):
        host, room = await self.host()
        self.assertEqual(len(room["key"]), R.KEY_LENGTH)
        guests = []
        for number in (2, 3, 4):
            guest, joined = await self.join(room["key"].lower())
            self.assertEqual((joined["t"], joined["id"]), ("joined", number))
            self.assertEqual(await host.get(), {"t": "peer", "id": number, "back": False})
            guests.append(guest)
        _, refused = await self.join(room["key"])
        self.assertEqual(refused["code"], "full")
        guests[1].binary(b"\x01hello")
        self.assertEqual(await host.get(), b"\x03hello")
        big = os.urandom(200000)
        host.binary(b"\x00" + big)
        for guest in guests:
            self.assertEqual(await guest.get(), b"\x01" + big)
        host.binary(b"\x04only you")
        self.assertEqual(await guests[2].get(), b"\x01only you")
        # A guest cannot write to another guest: it reaches the host instead.
        guests[0].binary(b"\x04psst")
        self.assertEqual(await host.get(), b"\x02psst")
        with self.assertRaises(asyncio.TimeoutError):
            await guests[2].get(0.1)

    async def test_split_message(self):
        host, room = await self.host()
        guest, _ = await self.join(room["key"])
        await host.get()
        guest.frame(2, b"\x01one ", False)
        guest.frame(9, b"ping")
        guest.frame(0, b"two")
        self.assertEqual(await host.get(), b"\x02one two")

    async def test_wrong_key_version_and_guessing(self):
        _, room = await self.host()
        guest, answer = await self.join("ZZZZZ" if room["key"] != "ZZZZZ" else "YYYYY")
        self.assertEqual(answer["code"], "no_room")
        # The same connection may try again with the right one.
        guest.say(t="join", game="other/9", key=room["key"])
        self.assertEqual((await guest.get())["code"], "version")
        guest.say(t="join", game=GAME, key=room["key"])
        self.assertEqual((await guest.get())["t"], "joined")
        for _ in range(R.FAILED_JOINS):
            _, answer = await self.join("-")
        _, answer = await self.join(room["key"])
        self.assertEqual(answer["code"], "busy", "guessing keys is slowed down")

    async def test_dropped_guest_returns_to_a_locked_room(self):
        host, room = await self.host()
        guest, joined = await self.join(room["key"])
        await host.get()
        host.say(t="lock", on=True)
        await asyncio.sleep(0.05)
        _, answer = await self.join(room["key"])
        self.assertEqual(answer["code"], "locked")
        guest.cut()
        self.assertEqual(await host.get(), {"t": "gone", "id": 2, "left": False})
        _, again = await self.join(room["key"], token=joined["token"])
        self.assertEqual((again["id"], again["back"]), (2, True))
        self.assertEqual(await host.get(), {"t": "peer", "id": 2, "back": True})

    async def test_host_returns_or_room_closes(self):
        host, room = await self.host()
        guest, _ = await self.join(room["key"])
        host.cut()
        self.assertEqual(await guest.get(), {"t": "host_lost"})
        thief = await self.connect()
        thief.say(t="host", game=GAME, key=room["key"], token="guess")
        self.assertEqual((await thief.get())["code"], "no_room")
        back = await self.connect()
        back.say(t="host", game=GAME, key=room["key"], token=room["token"])
        self.assertTrue((await back.get())["back"])
        self.assertEqual(await guest.get(), {"t": "host_back"})
        self.assertEqual(await back.get(), {"t": "peer", "id": 2, "back": True})
        back.cut()
        self.assertEqual(await guest.get(), {"t": "host_lost"})
        self.assertEqual(await guest.get(), {"t": "closed"})
        self.assertEqual(self.relay.rooms, {})

    async def test_host_leaves_and_kick(self):
        host, room = await self.host()
        first, _ = await self.join(room["key"])
        second, _ = await self.join(room["key"])
        host.say(t="kick", id=2)
        self.assertEqual(await first.get(), {"t": "closed"})
        host.leave()
        self.assertEqual(await second.get(), {"t": "closed"})

    async def test_rubbish_only_ends_its_own_connection(self):
        host, room = await self.host()
        for junk in (b"\x81\x05hello", b"\xff" * 40, os.urandom(300)):
            client = await self.connect()
            client.writer.write(junk)
        client = await self.connect()
        client.frame(1, b"[]")
        self.assertIsNone(await self.end(client))
        _, joined = await self.join(room["key"])
        self.assertEqual(joined["t"], "joined")

    async def end(self, client):
        try:
            return await client.get()
        except asyncio.IncompleteReadError:
            return None


if __name__ == "__main__":
    unittest.main()

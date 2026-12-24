#!/usr/bin/env python3
"""Plays online matches between real, separate game processes and checks them.

    python3 tools/net_test/run.py [scenario ...] [--godot PATH] [--keep DIR]

Starts the relay, then one headless game per player (tools/net_test/bot.gd).
For every five seconds of a match it compares what each guest has on its screen
with what the host says that side should see. Scenarios: see SCENARIOS.
"""
import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools", "relay"))


class Player:
    def __init__(self, test, name, *arguments):
        self.name, self.test, self.lines, self.log = name, test, [], []
        home = os.path.join(test.dir, "home_" + name)
        os.makedirs(home, exist_ok=True)
        env = dict(os.environ, HOME=home, XDG_DATA_HOME=home, XDG_CONFIG_HOME=home)
        self.process = subprocess.Popen(
            [test.godot, "--headless", "--path", ROOT, "res://tools/net_test/player.tscn", "--",
             f"--relay={test.relay}", f"--name={name}", *arguments],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env=env)
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()

    def read(self):
        for line in self.process.stdout:
            self.log.append(line)
            if line.startswith("NET "):
                self.lines.append(json.loads(line[4:]))
        with open(os.path.join(self.test.dir, self.name + ".log"), "a") as file:
            file.writelines(self.log)

    def said(self, key):
        return [line for line in self.lines if key in line]

    def wait_for(self, key, seconds=60):
        end = time.time() + seconds
        while time.time() < end:
            if self.said(key):
                return self.said(key)[0][key]
            if self.process.poll() is not None and not self.reader.is_alive():
                break
            time.sleep(0.05)
        raise AssertionError(f"{self.name} never said '{key}'; last: {self.lines[-3:]}")

    def finish(self, seconds):
        try:
            self.process.wait(seconds)
        except subprocess.TimeoutExpired:
            self.process.kill()
            raise AssertionError(f"{self.name} did not finish; last: {str(self.lines[-2:])[:400]}")
        self.reader.join(5)

    def notices(self):
        return [line["notice"] for line in self.said("notice")]


class Test:
    def __init__(self, name, godot, relay, directory):
        self.name, self.godot, self.relay = name, godot, relay
        self.dir = os.path.join(directory, name)
        os.makedirs(self.dir, exist_ok=True)
        self.players, self.problems, self.facts = [], [], []

    def start(self, name, *arguments):
        player = Player(self, name, *arguments)
        self.players.append(player)
        return player

    def room(self, guests, *host_arguments, guest_arguments=()):
        """A host and guests who join by its key."""
        host = self.start("Ada", "--role=host", f"--humans={guests + 1}", *host_arguments)
        key = host.wait_for("key")
        names = ["Bo", "Cy", "Di"][:guests]
        extra = list(guest_arguments) + [()] * (guests - len(guest_arguments))
        guests = []
        for i, name in enumerate(names):  # one after the other: seats go by who comes first
            guests.append(self.start(name, "--role=guest", f"--key={key}", *extra[i]))
            end = time.time() + 40
            while time.time() < end and f"{name} joined" not in host.notices():
                time.sleep(0.05)
        return [host] + guests

    def check(self, fact, text):
        if not fact:
            self.problems.append(text)

    def finish(self, seconds=100):
        end = time.time() + seconds
        for player in self.players:
            player.finish(max(1.0, end - time.time()))
        for player in self.players:
            text = "".join(player.log)
            errors = re.findall(r"^.*(?:SCRIPT ERROR|USER ERROR|Parse Error).*\n.*", text, re.M)
            errors += re.findall(r"^.*(?:corrupted|double free|signal 11|generated another ground).*", text, re.M)
            self.check(not errors, f"{player.name}: {len(errors)} errors, first: {errors[:1]}")
            self.check(player.process.returncode in (0, -signal.SIGKILL), f"{player.name}: exit code {player.process.returncode}")

    def compare(self, host, guest, start=5.0, end=1e9):
        """The guest's screen against the host's truth for that side."""
        gone = guest.said("go")
        side = str(gone[0]["side"])
        truths = [(line["t"], line["views"][side]) for line in host.said("views") if side in line["views"]]
        shows = [(line["t"], line["views"][side]) for line in guest.said("views") if side in line["views"]]
        samples = 0
        for t, screen in shows:
            if not start <= t <= end:
                continue
            truth = min(truths, key=lambda entry: abs(entry[0] - t))
            if abs(truth[0] - t) > 0.8:
                continue
            # A storm cuts sight to a quarter: half a second apart, the moment it
            # starts or ends cannot be compared.
            before = [entry for entry in truths if entry[0] < truth[0]]
            if before and before[-1][1]["weather"][0] != truth[1]["weather"][0]:
                continue
            truth = truth[1]
            samples += 1
            there, seen = set(truth["units"]), set(screen["units"])
            allowed = 2 + len(there) // 10  # born, dying or crossing the edge of sight just then
            self.check(len(there ^ seen) <= allowed, f"{guest.name} t={t:.0f}: units differ by {len(there ^ seen)} of {len(there)}")
            for unit in there & seen:
                a, b = truth["units"][unit], screen["units"][unit]
                self.check(a[:2] == b[:2], f"{guest.name} t={t:.0f}: unit {unit} is {b[:2]}, should be {a[:2]}")
                far = max(abs(a[4] - b[4]), abs(a[5] - b[5]))
                moved_layer = a[7] != b[7] or a[6] in (7, 8) or b[6] in (7, 8)
                self.check(far <= 160 or moved_layer, f"{guest.name} t={t:.0f}: unit {unit} is {far} px off")
            missing = {s for s in truth["structures"] if s not in screen["structures"]}
            self.check(len(missing) <= 1, f"{guest.name} t={t:.0f}: structures missing {missing}")
            self.check(abs(truth["lit"] - screen["lit"]) <= max(60, truth["lit"] * 0.12),
                       f"{guest.name} t={t:.0f}: sees {screen['lit']} cells, should be {truth['lit']}")
            for kind in ("2", "3", "-", "7"):
                a, b = truth["ground"].get(kind, 0), screen["ground"].get(kind, 0)
                self.check(abs(a - b) <= 25 + a * 0.15, f"{guest.name} t={t:.0f}: {b} cells of kind {kind}, should be {a}")
            self.check(abs(truth["coin"] - screen["coin"]) <= 160, f"{guest.name} t={t:.0f}: {screen['coin']} gold, should be {truth['coin']}")
            self.check(abs(truth["pop"] - screen["pop"]) <= 3, f"{guest.name} t={t:.0f}: population {screen['pop']}, should be {truth['pop']}")
        self.check(samples >= 2, f"{guest.name}: only {samples} moments to compare")
        self.facts.append(f"{guest.name} matched at {samples} moments")
        last = guest.said("received")
        if len(last) > 2:
            first, final = last[0], last[-1]
            seconds = max(1.0, final["t"] - first["t"])
            self.facts.append(f"{(final['received'] - first['received']) / seconds / 1000:.1f} kB per match second")


# ─── Scenarios ───

def two(test):
    """Two players, one against one, joined by key."""
    host, guest = test.room(1, "--faction=arcane", "--seconds=60", "--speed=2", guest_arguments=[("--faction=wild",)])
    test.finish()
    test.compare(host, guest)
    test.check(any(guest.said("lantern")) and guest.said("lantern")[0]["lantern"], "the guest could not build")
    own = guest.said("views")[-1]["views"]["1"]
    test.check(any(u[0] != "miner" and u[1] == 1 for u in own["units"].values()), "the guest's fighters never came")
    test.check(guest.said("upgrade_after")[0]["upgrade_after"] >= guest.said("upgrade_before")[0]["upgrade_before"], "upgrade")


def four(test):
    """Four players, everybody alone."""
    players = test.room(3, "--faction=brute", "--seconds=40", "--speed=1.5", guest_arguments=[
        ("--faction=wild",), ("--faction=arcane",), ("--faction=industrial",)])
    test.finish(130)
    for guest in players[1:]:
        test.compare(players[0], guest)
    test.check(sorted(p.said("go")[0]["side"] for p in players) == [0, 1, 2, 3], "sides are not 0 to 3")


def battle(test):
    """Four players, 100 fighters each, all fighting around the crater."""
    players = test.room(3, "--armies=100", "--toughness=3", "--seconds=36", "--speed=1", guest_arguments=[
        ("--faction=wild",), ("--faction=arcane",), ("--faction=industrial",)])
    test.finish(150)
    host = players[0]
    test.compare(host, players[1])
    dumps = {name.name: name.said("received") for name in players[1:]}
    for name, lines in dumps.items():
        rates = [(b["received"] - a["received"]) / max(0.1, b["t"] - a["t"]) / 1000 for a, b in zip(lines, lines[1:]) if b["t"] - a["t"] > 1]
        test.facts.append(f"{name} got up to {max(rates):.0f} kB/s")
    test.facts.append("host pays up to %.1f ms in one frame, units %s" % (max(line["tick_ms"] for line in host.said("tick_ms")),
                                                           [line["all_units"] for line in host.said("all_units")]))


def long(test):
    """Four minutes with storms, lava, the volcano and attacks, two people and two AI."""
    host, guest = test.room(1, "--faction=industrial", "--ai=2:2:2,3:2:3", "--seconds=240", "--speed=5", "--attack-at=130",
                            guest_arguments=[("--faction=brute", "--seconds=235", "--attack-at=110")])
    test.finish(150)
    test.compare(host, guest)
    for i, name in enumerate(("snowstorm", "volcano", "lava")):
        there = {round(l["t"] / 5) for l in host.said("views") if l["views"]["0"]["weather"][i]}
        seen = {round(l["t"] / 5) for l in guest.said("views") if l["views"]["1"]["weather"][i]}
        test.facts.append(f"{name}: host {len(there)}, guest {len(seen)} moments")
        test.check(there and len({t for t in there if t < 47} ^ seen) <= 3, f"{name} at the host {sorted(there)}, at the guest {sorted(seen)}")


def wrong_key(test):
    """A wrong key, then a full room."""
    lost = test.start("Lost", "--role=guest", "--key=QQQQQ")
    lost.finish(30)
    test.check(any("No room" in n for n in lost.notices()), f"told: {lost.notices()}")
    host = test.start("Ada", "--role=host", "--humans=9")
    key = host.wait_for("key")
    guests = [test.start(n, "--role=guest", f"--key={key.lower()}", "--team=0") for n in ("Bo", "Cy", "Di")]
    end = time.time() + 40
    while time.time() < end and sum("joined" in n for n in host.notices()) < 3:
        time.sleep(0.1)
    fifth = test.start("Ed", "--role=guest", f"--key={key}")
    fifth.finish(30)
    test.check(any("full" in n for n in fifth.notices()), f"the fifth was told: {fifth.notices()}")
    host.process.kill()
    for guest in guests:
        guest.process.kill()
    for player in test.players:
        player.reader.join(5)


def ai_slots(test):
    """Two people in one team against two AI commanders of different difficulty."""
    host, guest = test.room(1, "--faction=arcane", "--team=0", "--ai=2:0:1,3:3:1", "--seconds=75", "--speed=2.5",
                            guest_arguments=[("--faction=wild", "--team=0")])
    test.finish(130)
    test.compare(host, guest)
    sides = guest.said("setup")[0]["setup"]
    test.check([s[2:] for s in sides] == [[0, True, 1], [0, True, 1], [1, False, 0], [1, False, 3]], f"sides: {sides}")
    # Allies share sight: each has the other's units on screen all the time.
    for player, other in ((host, 1), (guest, 0)):
        for line in player.said("views")[2:]:
            view = line["views"][str(player.said("go")[0]["side"])]
            test.check(any(u[1] == other for u in view["units"].values()), f"{player.name} does not see its ally")
    last = [line for line in host.said("views") if line["t"] < 58][-1]["views"]  # Bo leaves at 60
    test.check([last[s]["smarts"] for s in "23"] == [0, 4] and [last[s]["ai"] for s in "0123"] == [False, False, True, True],
               "the commanders do not play at their own difficulty")
    test.facts.append("gold dug by the easy AI %d, by the nightmare AI %d" % (last["2"]["mined"], last["3"]["mined"]))
    test.check(last["3"]["mined"] > last["2"]["mined"], "the harder AI does not earn more")


def allies_win(test):
    """Allies against one: the last enemy keep falls, both win, and the room plays again."""
    host, guest, third = test.room(2, "--team=0", "--faction=brute", "--raze=2@12", "--seconds=60", "--speed=2", "--rounds=2",
                                   guest_arguments=[("--team=0", "--faction=wild", "--rounds=2"), ("--team=1", "--faction=arcane", "--rounds=2")])
    test.finish(130)
    for player in (host, guest, third):
        test.check(len(player.said("go")) == 2, f"{player.name} played {len(player.said('go'))} rounds")
        test.check(len(player.said("over")) == 2, f"{player.name} saw {len(player.said('over'))} results")
    winners = {p.name: p.said("over")[0]["over"] for p in (host, guest, third)}
    # Ada is the winner on her own machine; Bo sees her as the side she has there.
    test.check(winners["Ada"] in ("player", "enemy") and winners["Bo"] in ("player", "enemy"), f"winners: {winners}")
    test.check(winners["Cy"] in ("third", "enemy"), f"winners: {winners}")
    test.facts.append(f"winner as each names it: {winners}")


def fallen(test):
    """Everybody alone with two AI: a guest's keep falls, the match goes on, then ends."""
    host, guest = test.room(1, "--ai=2:1:2,3:1:3", "--raze=1@10,2@20,3@25", "--seconds=60", "--speed=2",
                            guest_arguments=[("--faction=wild",)])
    test.finish(130)
    test.check(host.said("over") and host.said("over")[0]["over"] == "player", f"host: {host.said('over')}")
    test.check(guest.said("over") and guest.said("over")[0]["over"] == "enemy", f"guest: {guest.said('over')}")
    late = [line for line in guest.said("views") if line["t"] > 12]
    test.check(late and "1" not in late[-1]["views"]["1"]["keeps"], "the guest's own keep still stands there")


def drop_and_return(test):
    """A guest's connection breaks and comes back within seconds."""
    host, guest = test.room(1, "--seconds=50", "--speed=1.5", guest_arguments=[("--faction=wild", "--drop-at=12")])
    test.finish(120)
    test.compare(host, guest, 20.0)
    test.check(guest.said("cut"), "the connection was never cut")
    test.check(any("lost the connection" in n for n in host.notices()), f"host told: {host.notices()}")
    test.check(not any("AI commander" in n for n in host.notices()), "an AI took over although the guest was back at once")


def takeover(test):
    """A guest's process dies: an AI takes over; the guest starts the game again and gets its side back."""
    host, guest = test.room(1, "--seconds=60", "--speed=1", guest_arguments=[("--faction=industrial", "--quit-at=8")])
    key = host.said("key")[0]["key"]
    guest.finish(90)
    end = time.time() + 40
    while time.time() < end and not any("AI commander" in n for n in host.notices()):
        time.sleep(0.1)
    test.check(any("AI commander" in n for n in host.notices()), f"host told: {host.notices()}")
    again = Player(test, "Bo", "--role=guest", f"--key={key}", "--seconds=1000")
    test.players[1] = again
    end = time.time() + 60
    while time.time() < end and not any("is back" in n for n in host.notices()):
        time.sleep(0.1)
    test.check(any("is back" in n for n in host.notices()), f"host told: {host.notices()}")
    test.finish(120)
    test.compare(host, again, again.said("views")[0]["t"] + 2 if again.said("views") else 0)


def host_drops(test):
    """The host's connection breaks: everybody waits, then the match goes on."""
    host, guest = test.room(1, "--seconds=40", "--speed=1.5", "--drop-at=12", guest_arguments=[("--faction=wild",)])
    test.finish(120)
    test.compare(host, guest, 18.0)


def host_leaves(test):
    """The host is gone for good: the guest is told and let out."""
    host, guest = test.room(1, "--seconds=1000", "--quit-at=10", guest_arguments=[("--seconds=1000",)])
    host.finish(90)
    # The relay in this test closes a lost host's room after a few seconds.
    test.check("closed the room" in guest.wait_for("overlay", 60), "the guest was not told")
    test.finish(30)


SCENARIOS = {f.__name__: f for f in (two, four, battle, long, wrong_key, ai_slots, allies_win, fallen, drop_and_return, takeover,
                                     host_drops, host_leaves)}


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("scenarios", nargs="*", default=list(SCENARIOS), help=", ".join(SCENARIOS))
    options.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    options.add_argument("--keep", help="folder for the logs (default: thrown away)")
    options.add_argument("--port", type=int, default=8399)
    options = options.parse_args()
    directory = options.keep or tempfile.mkdtemp(prefix="net_test_")
    relay = subprocess.Popen([sys.executable, os.path.join(ROOT, "tools", "relay", "relay.py"),
                              "--port", str(options.port), "--host-grace", "20"], stdout=subprocess.DEVNULL)
    failed = 0
    try:
        time.sleep(0.5)
        for name in options.scenarios:
            started = time.time()
            test = Test(name, options.godot, f"ws://127.0.0.1:{options.port}", directory)
            try:
                SCENARIOS[name](test)
            except (AssertionError, IndexError, KeyError) as problem:
                test.problems.append(f"{type(problem).__name__}: {problem}")
            for player in test.players:
                if player.process.poll() is None:
                    player.process.kill()
            print(f"{'FAILED' if test.problems else 'ok    '} {name} ({time.time() - started:.0f} s): "
                  f"{SCENARIOS[name].__doc__} {'; '.join(test.facts)}", flush=True)
            for problem in test.problems[:12]:
                print("         - " + str(problem)[:300], flush=True)
            failed += bool(test.problems)
    finally:
        relay.kill()
        if not options.keep:
            shutil.rmtree(directory, ignore_errors=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

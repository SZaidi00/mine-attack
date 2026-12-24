#!/usr/bin/env python3
"""Author the four signature units (one per faction) as GLBs.

Same workshop as gen_unit_glbs.py (Pillow only, no network): Oracle (Arcane),
Yeti (Brute), Steambot (Industrial), Treant (Wild). Models face -Z; named
nodes are the parts UnitModel3D and SignatureMotion3D move.
"""

from __future__ import annotations

import math

import gen_unit_glbs as lab
from gen_unit_glbs import UnitModel, Vec3, vadd

HEIGHT = {"oracle": 0.66, "yeti": 0.70, "steambot": 0.66, "treant": 0.74}
PARTS = {
    "oracle": {"Spin", "Ring", "ArmL", "ArmR"},
    "yeti": {"ArmL", "ArmR", "LegL", "LegR"},
    "steambot": {"ArmL", "ArmR", "LegL", "LegR", "Tool"},
    "treant": {"ArmL", "ArmR", "LegL", "LegR"},
}
lab.KIND_PALETTE.update({
    "oracle": {"cloth": (66, 48, 108), "body": (24, 18, 38), "steel": (176, 186, 206), "skin": (150, 170, 235)},
    # Off-white fur and a slate mane: pure white would vanish on the snow.
    "yeti": {"cloth": (202, 214, 228), "skin": (92, 128, 162), "steel": (238, 228, 200), "body": (40, 48, 62), "wood": (70, 88, 114)},
    "steambot": {"steel": (104, 112, 122), "body": (52, 58, 66), "wood": (150, 112, 62)},
    "treant": {"wood": (104, 80, 56), "cloth": (70, 112, 48), "body": (74, 56, 40), "steel": (106, 146, 62)},
})
lab.PLAIN_MODELS.update({kind: (PARTS[kind], (HEIGHT[kind] - 0.01, HEIGHT[kind] + 0.01)) for kind in HEIGHT})
SIDES = ((-1, "L"), (1, "R"))


def arc(a0: float, a1: float, n: int, point) -> list[Vec3]:
    return [point(a0 + (a1 - a0) * i / n) for i in range(n + 1)]


def crystal(model: UnitModel, node: int, material: str, at: Vec3, radius: float, up: float, down: float,
            sides: int = 6, tilt: tuple[float, float] = (0.0, 0.0)) -> None:
    """A faceted double-ended crystal: two rings and two points."""
    def ring(y: float, r: float) -> list[Vec3]:
        return [(at[0] + math.cos(math.tau * i / sides) * r + tilt[0] * y, at[1] + y, at[2] + math.sin(math.tau * i / sides) * r + tilt[1] * y)
                for i in range(sides)]
    top, high, low, bottom = ring(up, 0.0)[0], ring(up * 0.45, radius), ring(-down * 0.25, radius * 0.92), ring(-down, 0.0)[0]
    faces = []
    for i in range(sides):
        j = (i + 1) % sides
        faces += [(top, high[j], high[i]), (high[i], high[j], low[j]), (high[i], low[j], low[i]), (low[i], low[j], bottom)]
    model.triangles(node, material, faces)


def hoop(model: UnitModel, node: int, material: str, y: float, major: float, minor: float, segments: int = 24) -> None:
    points = [(math.cos(math.tau * i / segments) * major, y, math.sin(math.tau * i / segments) * major) for i in range(segments + 1)]
    model.tube(node, material, points, [minor] * (segments + 1), 6, False)


def tufts(m: UnitModel, parent: int, mat: str, c: Vec3, r: tuple[float, float], n: int, length: float, down: float = 0.6,
          w: float = 0.026, seed: float = 0.0, lo: float = 0.0, hi: float = math.tau) -> None:
    """Ring of pointed fur locks around c, hanging outwards and down."""
    for i in range(n):
        a = lo + (hi - lo) * (i + 0.5 * (seed % 2)) / n
        x, z = math.cos(a), math.sin(a)
        L = length * (1 + 0.25 * math.sin(i * 2.3 + seed))
        p = (c[0] + x * r[0], c[1], c[2] + z * r[1])
        m.tube(parent, mat, [(p[0] - x * w * 0.7, p[1] + 0.012, p[2] - z * w * 0.7), (p[0] + x * L * 0.25, p[1] - L * 0.4 * down, p[2] + z * L * 0.25), (p[0] + x * L * (1 - down * 0.7), p[1] - L * down, p[2] + z * L * (1 - down * 0.7))], [w, w * 0.8, 0.001], 4)


def add_oracle(m: UnitModel) -> None:
    b = m.body
    # Robe hangs in the air and ends in a torn hem.
    m.tube(b, "cloth", [(0, 0.10, 0.03), (0, 0.17, 0.015), (0, 0.27, 0), (0, 0.36, 0), (0, 0.42, 0)], [(0.055, 0.045), (0.105, 0.085), (0.098, 0.078), (0.088, 0.066), (0.06, 0.05)], 20)
    for i in range(9):
        a = math.tau * i / 9
        x, z = math.cos(a), math.sin(a)
        m.tube(b, "cloth", [(x * 0.085, 0.20, z * 0.07 + 0.01), (x * 0.098, 0.11, z * 0.08 + 0.02), (x * 0.06, 0.015 + 0.03 * (i % 2), z * 0.05 + 0.055)], [0.034, 0.026, 0.003], 7)
    # Team tabard in front and back, accent hem.
    for s in (-1, 1):
        m.tube(b, "team", [(0, 0.405, s * 0.055), (0, 0.33, s * 0.082), (0, 0.22, s * 0.092), (0, 0.125, s * 0.088 + 0.008)], [(0.046, 0.01), (0.052, 0.01), (0.05, 0.01), (0.012, 0.008)], 8)
    hoop(m, b, "accent", 0.275, 0.101, 0.009, 24)
    crystal(m, b, "glow_staff", (0, 0.335, -0.092), 0.02, 0.034, 0.034, 6)
    # Mantle and hood with nothing in it but eyes.
    m.ellipsoid(b, "team", (0, 0.415, 0.005), (0.125, 0.05, 0.092), 18, 8)
    for s in (-1, 1):
        m.tube(b, "accent", [(s * 0.10, 0.43, 0.0), (s * 0.145, 0.465, 0.0), (s * 0.165, 0.52, 0.012)], [0.026, 0.018, 0.002], 7)
    m.ellipsoid(b, "cloth", (0, 0.505, 0.012), (0.082, 0.092, 0.085), 18, 11, lambda t, p, v: (v[0], v[1] + (0.03 if v[1] > 0.56 else 0), v[2] + (0.035 if v[1] > 0.56 else 0)))
    m.ellipsoid(b, "body", (0, 0.492, -0.03), (0.06, 0.066, 0.052), 16, 9)
    m.tube(b, "accent", arc(-0.9, math.pi + 0.9, 18, lambda a: (math.cos(a) * 0.068, 0.495 + math.sin(a) * 0.078, -0.052 + 0.012 * abs(math.sin(a)))), [0.008] * 19, 6)
    for s in (-1, 1):
        m.ellipsoid(b, "glow_eyes", (s * 0.025, 0.497, -0.078), (0.014, 0.009, 0.008), 9, 6)
    # Hands float free, raised around an orb of light.
    for s, n in ((-1, "ArmL"), (1, "ArmR")):
        arm = m.node(n, b, (s * 0.125, 0.40, 0))
        m.tube(arm, "cloth", [(0, 0, 0), (s * 0.055, -0.045, -0.03), (s * 0.045, -0.085, -0.095)], [0.036, 0.044, 0.055], 12)
        m.tube(arm, "accent", [(s * 0.045, -0.083, -0.092), (s * 0.044, -0.089, -0.102)], [0.057, 0.057], 12)
        m.ellipsoid(arm, "skin", (s * 0.03, -0.085, -0.135), (0.022, 0.02, 0.028), 10, 6)
        for k in (-1, 0, 1):
            m.tube(arm, "skin", [(s * 0.03 + k * 0.012, -0.082, -0.15), (s * 0.022 + k * 0.015, -0.066, -0.182)], [0.008, 0.004], 6)
    spin = m.node("Spin", b, (0, 0.345, -0.20))
    crystal(m, spin, "glow_staff", (0, 0, 0), 0.045, 0.075, 0.075, 8)
    # Halo of shards behind the head.
    ring = m.node("Ring", b, (0, 0.53, 0.085))
    m.tube(ring, "steel", [(math.cos(math.tau * i / 28) * 0.125, math.sin(math.tau * i / 28) * 0.125, 0) for i in range(29)], [0.007] * 29, 6, False)
    for i in range(8):
        a = math.tau * i / 8 + math.pi / 8
        r = 0.15 if i % 2 else 0.165
        c, q = math.cos(a), math.sin(a)
        L = 0.032 if i % 2 else 0.05
        m.tube(ring, "accent" if i % 2 else "team", [(c * (r - 0.02), q * (r - 0.02), 0), (c * r, q * r, 0), (c * (r + L), q * (r + L), 0)], [0.004, 0.015, 0.001], 5)


def add_yeti(m: UnitModel) -> None:
    b = m.body
    # A mountain of white fur, wider at the shoulders, with a bare blue chest.
    m.tube(b, "cloth", [(0, 0.15, 0.02), (0, 0.20, 0.02), (0, 0.30, 0.015), (0, 0.42, 0.01), (0, 0.51, 0.02), (0, 0.55, 0.03)], [(0.08, 0.07), (0.125, 0.105), (0.135, 0.112), (0.165, 0.125), (0.14, 0.11), (0.05, 0.04)], 14)
    for y, r, n, L in ((0.50, (0.14, 0.105), 13, 0.085), (0.40, (0.158, 0.118), 12, 0.09), (0.30, (0.135, 0.108), 11, 0.085), (0.21, (0.122, 0.10), 12, 0.085)):
        tufts(m, b, "cloth", (0, y, 0.015), r, n, L, 0.8, 0.034, y * 100)
    m.ellipsoid(b, "skin", (0, 0.355, -0.075), (0.082, 0.088, 0.05), 12, 8)
    # Head sunk between the shoulders: blue face, heavy brow, underbite.
    m.ellipsoid(b, "cloth", (0, 0.56, -0.045), (0.095, 0.088, 0.085), 12, 8)
    tufts(m, b, "cloth", (0, 0.60, -0.04), (0.075, 0.06), 11, 0.075, -0.35, 0.028, 1)
    tufts(m, b, "cloth", (0, 0.52, -0.055), (0.082, 0.068), 8, 0.08, 0.9, 0.026, 0, math.pi * 1.02, math.pi * 1.98)
    m.ellipsoid(b, "skin", (0, 0.553, -0.105), (0.064, 0.058, 0.04), 12, 8)
    m.tube(b, "skin", [(-0.062, 0.582, -0.118), (0, 0.572, -0.146), (0.062, 0.582, -0.118)], [0.015, 0.019, 0.015], 9)
    m.ellipsoid(b, "body", (0, 0.548, -0.148), (0.015, 0.011, 0.009), 9, 6)
    m.tube(b, "body", [(-0.04, 0.515, -0.134), (0, 0.522, -0.143), (0.04, 0.515, -0.134)], [0.005, 0.012, 0.005], 8)
    for s, n in SIDES:
        m.ellipsoid(b, "glow_eyes", (s * 0.029, 0.56, -0.143), (0.013, 0.011, 0.007), 10, 6)
        m.tube(b, "steel", [(s * 0.027, 0.508, -0.14), (s * 0.034, 0.53, -0.153), (s * 0.034, 0.558, -0.156)], [0.010, 0.008, 0.001], 7)
        # Ram horns in the trim color's rings.
        horn = [(s * 0.07, 0.605, -0.045), (s * 0.125, 0.62, -0.03), (s * 0.158, 0.585, -0.03), (s * 0.152, 0.535, -0.06), (s * 0.122, 0.525, -0.10)]
        m.tube(b, "steel", horn, [0.029, 0.029, 0.025, 0.017, 0.001], 10)
        m.tube(b, "accent", [(s * 0.10, 0.615, -0.037), (s * 0.118, 0.621, -0.032)], [0.032, 0.032], 10)
        # Arms down to the knees, dark knuckles.
        arm = m.node("Arm" + n, b, (s * 0.165, 0.465, 0))
        m.tube(arm, "cloth", [(-s * 0.02, 0.01, 0), (s * 0.035, -0.03, 0), (s * 0.065, -0.13, -0.01), (s * 0.06, -0.235, -0.04)], [0.06, 0.068, 0.058, 0.062], 10)
        for y, L in ((-0.04, 0.07), (-0.12, 0.07), (-0.20, 0.075)):
            tufts(m, arm, "cloth", (s * 0.055, y, -0.012 - 0.1 * abs(y)), (0.05, 0.05), 6, L, 0.85, 0.03, -y * 90)
        m.tube(arm, "accent", [(s * 0.062, -0.222, -0.036), (s * 0.06, -0.25, -0.046)], [0.067, 0.064], 14)
        m.ellipsoid(arm, "skin", (s * 0.057, -0.285, -0.06), (0.054, 0.046, 0.054), 10, 7)
        for k in range(4):
            x = s * 0.057 + (k - 1.5) * 0.024
            m.ellipsoid(arm, "skin", (x, -0.298, -0.104), (0.0135, 0.022, 0.018), 8, 5)
            m.tube(arm, "body", [(x, -0.308, -0.112), (x, -0.335, -0.122)], [0.008, 0.001], 5)
        leg = m.node("Leg" + n, b, (s * 0.075, 0.185, 0.01))
        m.tube(leg, "cloth", [(0, 0.02, 0), (s * 0.008, -0.07, -0.005), (s * 0.01, -0.135, 0)], [0.068, 0.063, 0.05], 12)
        tufts(m, leg, "cloth", (s * 0.008, -0.075, 0), (0.05, 0.05), 9, 0.075, 0.9, 0.027, 1)
        m.ellipsoid(leg, "skin", (s * 0.012, -0.158, -0.03), (0.056, 0.028, 0.078), 12, 7)
        for k in (-1, 0, 1):
            m.tube(leg, "body", [(s * 0.012 + k * 0.03, -0.16, -0.095), (s * 0.012 + k * 0.033, -0.177, -0.122)], [0.011, 0.001], 6)
    # Slate mane from the crown down the back.
    tufts(m, b, "wood", (0, 0.575, 0.0), (0.08, 0.05), 7, 0.11, 0.75, 0.034, 1, 0.15, math.pi - 0.15)
    tufts(m, b, "wood", (0, 0.50, 0.03), (0.13, 0.11), 8, 0.12, 0.8, 0.038, 2, 0.2, math.pi - 0.2)
    tufts(m, b, "wood", (0, 0.41, 0.03), (0.11, 0.12), 6, 0.12, 0.85, 0.038, 3, 0.4, math.pi - 0.4)
    # Team kilt and shoulder strap over the fur.
    m.tube(b, "team", [(0, 0.225, 0.012), (0, 0.262, 0.012)], [(0.15, 0.128), (0.151, 0.128)], 22)
    m.tube(b, "team", [(0, 0.24, -0.125), (0, 0.165, -0.14), (0, 0.095, -0.13)], [(0.058, 0.012), (0.052, 0.011), (0.034, 0.007)], 8)
    m.tube(b, "team", [(0.155, 0.49, -0.055), (0.085, 0.415, -0.138), (-0.03, 0.325, -0.142), (-0.125, 0.25, -0.09)], [(0.023, 0.016)] * 4, 8)
    m.ellipsoid(b, "accent", (0, 0.243, -0.135), (0.03, 0.028, 0.014), 13, 7)


def add_steambot(m: UnitModel) -> None:
    b = m.body
    # Boiler belly with a furnace window behind a grille.
    m.tube(b, "team", [(0, 0.185, 0), (0, 0.205, 0), (0, 0.26, 0), (0, 0.37, 0), (0, 0.42, 0), (0, 0.445, 0)], [(0.075, 0.07), (0.115, 0.105), (0.135, 0.12), (0.135, 0.12), (0.11, 0.10), (0.06, 0.055)], 24)
    for y, r in ((0.235, 0.133), (0.39, 0.131)):
        m.tube(b, "accent", [(0, y - 0.01, 0), (0, y + 0.01, 0)], [(r + 0.008, r - 0.006)] * 2, 24)
        for i in range(12):
            a = math.tau * i / 12
            m.ellipsoid(b, "steel", (math.cos(a) * (r + 0.009), y, math.sin(a) * (r - 0.005)), (0.007, 0.007, 0.007), 6, 4)
    m.ellipsoid(b, "glow_lamp", (0, 0.312, -0.112), (0.048, 0.048, 0.018), 16, 8)
    m.torus(b, "accent", (0, 0.312, -0.122), 0.052, 0.011, 20, 7)
    for x in (-0.024, 0, 0.024):
        m.tube(b, "body", [(x, 0.27 if x else 0.262, -0.131), (x, 0.354 if x else 0.362, -0.131)], [0.005, 0.005], 6)
    # Head: a dome with lamp eyes and a jaw grille.
    m.tube(b, "body", [(0, 0.435, 0), (0, 0.465, 0)], [0.045, 0.045], 14)
    m.tube(b, "steel", [(0, 0.455, -0.004), (0, 0.47, -0.004), (0, 0.52, -0.004), (0, 0.555, -0.004), (0, 0.575, -0.004)], [(0.078, 0.072), (0.088, 0.082), (0.088, 0.082), (0.062, 0.058), (0.012, 0.012)], 20)
    m.tube(b, "accent", [(0, 0.513, -0.004), (0, 0.524, -0.004)], [(0.092, 0.086)] * 2, 20)
    for s in (-1, 1):
        m.ellipsoid(b, "glow_eyes", (s * 0.034, 0.497, -0.084), (0.02, 0.02, 0.012), 12, 7)
        m.torus(b, "accent", (s * 0.034, 0.497, -0.088), 0.022, 0.0055, 14, 6)
        m.tube(b, "body", [(s * 0.012, 0.523, -0.099), (s * 0.058, 0.535, -0.085)], [0.009, 0.008], 6)
    for x in (-0.03, -0.01, 0.01, 0.03):
        m.tube(b, "body", [(x, 0.458, -0.077), (x, 0.476, -0.085)], [0.0045, 0.0045], 5)
    # Smoke stacks on the back.
    for s in (-1, 1):
        m.tube(b, "steel", [(s * 0.062, 0.37, 0.09), (s * 0.062, 0.47, 0.105), (s * 0.062, 0.535, 0.105), (s * 0.062, 0.545, 0.105), (s * 0.062, 0.575, 0.105)], [0.02, 0.02, 0.02, 0.03, 0.027], 12)
        m.ellipsoid(b, "glow_lamp", (s * 0.062, 0.576, 0.105), (0.019, 0.004, 0.019), 9, 5)
        # Shoulder balls.
        m.ellipsoid(b, "steel", (s * 0.145, 0.385, 0), (0.05, 0.05, 0.05), 14, 9)
    # Cannon on the right shoulder, aimed high.
    tool = m.node("Tool", b, (0.135, 0.445, 0.015))
    m.ellipsoid(tool, "body", (0, 0, 0.0), (0.05, 0.046, 0.05), 12, 8)
    m.tube(tool, "steel", [(0, 0.0, 0.0), (0, 0.05, -0.055), (0, 0.115, -0.125), (0, 0.128, -0.139)], [0.05, 0.046, 0.049, 0.062], 18, False)
    m.tube(tool, "body", [(0, 0.135, -0.146), (0, 0.05, -0.055)], [0.041, 0.034], 14)
    for t in (0.04, 0.095):
        m.tube(tool, "accent", [(0, t - 0.005, -t - 0.006 + 0.012), (0, t + 0.005, -t - 0.006)], [0.054, 0.054], 18)
    for s, n in ((-1, "ArmL"), (1, "ArmR")):
        arm = m.node(n, b, (s * 0.165, 0.38, 0))
        m.tube(arm, "body", [(0, 0, 0), (s * 0.035, -0.075, 0)], [0.024, 0.022], 10)
        m.ellipsoid(arm, "accent", (s * 0.037, -0.085, 0), (0.031, 0.031, 0.031), 11, 7)
        m.tube(arm, "team", [(s * 0.037, -0.095, -0.004), (s * 0.035, -0.13, -0.02), (s * 0.032, -0.20, -0.048)], [0.034, 0.049, 0.053], 14)
        m.tube(arm, "accent", [(s * 0.032, -0.192, -0.045), (s * 0.032, -0.205, -0.05)], [0.057, 0.057], 14)
        for a in (0.5, 2.6, 4.7):
            x, y = math.cos(a) * 0.034, math.sin(a) * 0.034
            m.tube(arm, "steel", [(s * 0.032 + x, -0.20 + y * 0.4, -0.05 + y * 0.6), (s * 0.032 + x * 1.5, -0.245 + y * 0.4, -0.07 + y), (s * 0.032 + x * 0.5, -0.285, -0.085 + y * 0.4)], [0.015, 0.015, 0.005], 8)
    for s, n in ((-1, "LegL"), (1, "LegR")):
        leg = m.node(n, b, (s * 0.07, 0.205, 0))
        m.tube(leg, "body", [(0, 0.01, 0), (s * 0.008, -0.08, 0)], [0.028, 0.026], 10)
        m.ellipsoid(leg, "accent", (s * 0.008, -0.075, -0.006), (0.036, 0.032, 0.036), 11, 7)
        m.tube(leg, "steel", [(s * 0.008, -0.085, 0), (s * 0.01, -0.17, 0)], [0.037, 0.05], 14)
        m.tube(leg, "body", [(s * 0.01, -0.165, -0.012), (s * 0.01, -0.182, -0.012), (s * 0.01, -0.204, -0.012)], [(0.052, 0.066), (0.062, 0.078), (0.062, 0.078)], 14)


def add_treant(model: UnitModel) -> None:
    body = model.body

    def bark(_t: float, _p: float, v: Vec3) -> Vec3:
        ridge = 1.0 + 0.09 * math.sin(math.atan2(v[2], v[0]) * 7.0)
        return (v[0] * ridge, v[1], v[2] * ridge)

    model.tube(body, "wood", [(0, 0.19, 0.01), (0.005, 0.28, 0.0), (0, 0.40, -0.005), (0, 0.50, 0.0)], [(0.095, 0.08), (0.08, 0.068), (0.10, 0.08), (0.075, 0.066)], 14)
    model.ellipsoid(body, "wood", (0, 0.40, 0), (0.115, 0.12, 0.09), 18, 10, bark)
    # Face: brow, glowing eyes, a crooked mouth.
    for side in (-1, 1):
        model.ellipsoid(body, "glow_eyes", (side * 0.036, 0.435, -0.085), (0.015, 0.012, 0.012), 8, 5)
        model.tube(body, "body", [(side * 0.012, 0.445, -0.093), (side * 0.065, 0.468, -0.082)], [0.012, 0.007], 6)
    model.tube(body, "body", [(-0.035, 0.385, -0.088), (0.0, 0.375, -0.096), (0.035, 0.39, -0.088)], [0.006, 0.011, 0.006], 6)
    model.tube(body, "wood", [(0, 0.425, -0.085), (0, 0.405, -0.118)], [0.016, 0.008], 7)
    # Team sash across the trunk, accent berries.
    model.tube(body, "team", [(math.sin(a) * 0.118, 0.30 + math.sin(a) * 0.075, -math.cos(a) * 0.098) for a in [math.tau * i / 20 for i in range(21)]], [(0.012, 0.024)] * 21, 6, False)
    # Crown of leaves with a few team-colored tufts.
    for x, y, z, r, material in ((0, 0.61, 0.01, 0.125, "cloth"), (-0.10, 0.56, 0.02, 0.085, "steel"), (0.105, 0.565, 0.005, 0.09, "cloth"), (0.02, 0.565, 0.09, 0.085, "steel"),
                                 (-0.03, 0.555, -0.075, 0.06, "cloth"), (0.05, 0.68, 0.0, 0.07, "steel"), (-0.055, 0.67, 0.03, 0.065, "team"), (0.13, 0.62, 0.05, 0.05, "team")):
        model.ellipsoid(body, material, (x, y, z), (r, r * 0.78, r), 11, 7,
                        lambda t, p, v, c=(x, y, z): vadd(c, tuple((v[i] - c[i]) * (1.0 + 0.10 * math.sin(t * 5.0) * math.sin(p * 4.0)) for i in range(3))))
    for x, y, z in ((-0.12, 0.60, -0.05), (0.08, 0.63, -0.10), (0.01, 0.69, -0.07), (0.15, 0.58, -0.05), (-0.05, 0.60, -0.115)):
        model.ellipsoid(body, "accent", (x, y, z), (0.014, 0.014, 0.014), 7, 5)
    for side, name in ((-1, "ArmL"), (1, "ArmR")):
        arm = model.node(name, body, (side * 0.105, 0.455, 0.0))
        model.tube(arm, "wood", [(0, 0, 0), (side * 0.075, -0.05, -0.01), (side * 0.095, -0.17, -0.035), (side * 0.085, -0.25, -0.06)], [0.04, 0.032, 0.036, 0.042], 10)
        for i, spread in enumerate((-0.035, 0.0, 0.035)):
            model.tube(arm, "body", [(side * 0.085, -0.25, -0.06), (side * 0.085 + spread, -0.31, -0.085 - 0.008 * i), (side * 0.085 + spread * 1.4, -0.345, -0.10)], [0.017, 0.012, 0.002], 6)
        model.ellipsoid(arm, "cloth", (side * 0.045, 0.02, 0.01), (0.052, 0.04, 0.05), 9, 6)
    for side, name in ((-1, "LegL"), (1, "LegR")):
        leg = model.node(name, body, (side * 0.055, 0.215, 0.005))
        model.tube(leg, "wood", [(0, 0.01, 0), (side * 0.012, -0.10, 0), (side * 0.018, -0.195, 0)], [0.05, 0.042, 0.05], 10)
        for a in (-2.4, -1.57, -0.7, 0.9, 2.2):
            model.tube(leg, "wood", [(side * 0.018, -0.18, 0), (side * 0.018 + math.cos(a) * 0.05, -0.20, math.sin(a) * 0.05), (side * 0.018 + math.cos(a) * 0.085, -0.213, math.sin(a) * 0.09)], [0.022, 0.015, 0.002], 6)


BUILDERS = {"oracle": add_oracle, "yeti": add_yeti, "steambot": add_steambot, "treant": add_treant}


def main() -> None:
    for kind, build in BUILDERS.items():
        model = UnitModel(kind)
        build(model)
        model.normalize_height(HEIGHT[kind])
        model.merge_paint()
        path = lab.OUT_DIR / f"{kind}.glb"
        path.write_bytes(lab.GLBWriter().write(model))
        stats = lab.validate(path)
        print(f"{kind:10s} {stats['triangles']:4d} tris  h={stats['height']:0.3f}  w={stats['width']:0.3f}  d={stats['depth']:0.3f}")


if __name__ == "__main__":
    main()

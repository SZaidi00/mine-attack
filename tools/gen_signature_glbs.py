#!/usr/bin/env python3
"""Author the four signature units (one per faction) as GLBs.

Same workshop as gen_unit_glbs.py (Pillow only, no network): Prism (Arcane),
Mammoth (Brute), Mortar (Industrial), Treant (Wild). Models face -Z; named
nodes are the parts UnitModel3D moves.
"""

from __future__ import annotations

import math

import gen_unit_glbs as lab
from gen_unit_glbs import UnitModel, Vec3, vadd

HEIGHT = {"prism": 0.46, "mammoth": 0.62, "mortar": 0.42, "treant": 0.74}
PARTS = {
    "prism": {"Spin", "Ring"},
    "mammoth": {"LegL", "LegR", "LegBL", "LegBR", "Tail", "Tool"},
    "mortar": {"Tool", "WheelL", "WheelR"},
    "treant": {"ArmL", "ArmR", "LegL", "LegR"},
}
lab.KIND_PALETTE.update({
    "mammoth": {"wood": (112, 74, 50), "cloth": (78, 50, 36), "steel": (228, 217, 190)},
    "mortar": {"steel": (84, 92, 102), "wood": (112, 80, 48)},
    "treant": {"wood": (104, 80, 56), "cloth": (70, 112, 48), "body": (74, 56, 40), "steel": (106, 146, 62)},
    "prism": {"steel": (150, 160, 180)},
})
lab.PLAIN_MODELS.update({kind: (PARTS[kind], (HEIGHT[kind] - 0.01, HEIGHT[kind] + 0.01)) for kind in HEIGHT})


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


def wheel(model: UnitModel, node: int, side: int, radius: float, width: float) -> None:
    """A spoked wheel standing in the YZ plane, axle along X."""
    rim = [(side * width * 0.5, math.cos(math.tau * i / 18) * radius, math.sin(math.tau * i / 18) * radius) for i in range(19)]
    model.tube(node, "steel", rim, [(width * 0.5, 0.012)] * 19, 6, False)
    model.tube(node, "accent", [(0.0, 0.0, 0.0), (side * width * 1.3, 0.0, 0.0)], [0.026, 0.018], 10)
    for i in range(8):
        a = math.tau * i / 8
        model.tube(node, "wood", [(side * width * 0.5, 0.0, 0.0), (side * width * 0.5, math.cos(a) * radius, math.sin(a) * radius)], [0.011, 0.009], 6)


def add_prism(model: UnitModel) -> None:
    body = model.body
    spin = model.node("Spin", body, (0.0, 0.25, 0.0))
    crystal(model, spin, "glow_staff", (0, 0, 0), 0.085, 0.21, 0.19)
    for i in range(3):
        a = math.tau * i / 3 + 0.4
        crystal(model, spin, "team", (math.cos(a) * 0.075, -0.06, math.sin(a) * 0.075), 0.03, 0.12, 0.10, 5, (math.cos(a) * 0.35, math.sin(a) * 0.35))
    ring = model.node("Ring", body, (0.0, 0.25, 0.0))
    hoop(model, ring, "steel", 0.0, 0.165, 0.011)
    hoop(model, ring, "team", 0.0, 0.185, 0.008)
    for i in range(6):
        a = math.tau * i / 6
        at = (math.cos(a) * 0.176, 0.0, math.sin(a) * 0.176)
        if i % 2 == 0:
            crystal(model, ring, "accent", at, 0.024, 0.075, 0.055, 5)
        else:
            model.ellipsoid(ring, "team", at, (0.02, 0.02, 0.02), 8, 5)


def add_mammoth(model: UnitModel) -> None:
    body = model.body

    def hump(_t: float, _p: float, v: Vec3) -> Vec3:
        lift = 0.055 * max(0.0, 1.0 - abs(v[2] + 0.10) / 0.16) if v[1] > 0.36 else 0.0
        shaggy = 0.012 * math.sin(v[2] * 55.0 + v[0] * 30.0) if v[1] < 0.33 else 0.0
        return (v[0], v[1] + lift + shaggy, v[2])

    model.ellipsoid(body, "wood", (0, 0.35, 0.05), (0.165, 0.155, 0.25), 18, 11, hump)
    # A long dark skirt of fur under the belly.
    for side in (-1, 1):
        for i in range(7):
            z = -0.13 + i * 0.055
            model.tube(body, "cloth", [(side * 0.145, 0.33, z), (side * 0.165, 0.23, z + 0.01), (side * 0.15, 0.155 + 0.015 * (i % 2), z + 0.016)], [0.034, 0.026, 0.003], 6)
    # Team blanket over the back, held by accent straps.
    model.ellipsoid(body, "team", (0, 0.372, 0.075), (0.172, 0.158, 0.155), 16, 9,
                    lambda _t, _p, v: (v[0], max(v[1], 0.335), v[2]))
    for z in (-0.045, 0.195):
        model.tube(body, "accent", [(math.sin(a) * 0.174, 0.372 + math.cos(a) * (0.153 if z > 0 else 0.168), z) for a in [(-1.7 + 3.4 * i / 12) for i in range(13)]], [0.011] * 13, 6)
    # Head, crown of hair, ears, trunk and tusks move together (the swing).
    head = model.node("Tool", body, (0, 0.40, -0.17))
    model.ellipsoid(head, "wood", (0, 0.035, -0.10), (0.105, 0.125, 0.105), 14, 9)
    model.ellipsoid(head, "cloth", (0, 0.145, -0.075), (0.065, 0.055, 0.06), 12, 7)
    model.tube(head, "wood", [(0, 0.02, -0.19), (0, -0.09, -0.245), (0, -0.21, -0.245), (0, -0.275, -0.285), (0, -0.245, -0.325)], [0.052, 0.042, 0.031, 0.025, 0.017], 10)
    for side in (-1, 1):
        model.tube(head, "steel", [(side * 0.06, -0.05, -0.17), (side * 0.115, -0.17, -0.25), (side * 0.125, -0.19, -0.36), (side * 0.07, -0.10, -0.45)], [0.025, 0.022, 0.016, 0.002], 9)
        model.tube(head, "accent", [(side * 0.108, -0.155, -0.238), (side * 0.117, -0.176, -0.262)], [0.027, 0.026], 9)
        model.ellipsoid(head, "glow_eyes", (side * 0.085, 0.055, -0.165), (0.013, 0.012, 0.012), 8, 5)
        model.ellipsoid(head, "cloth", (side * 0.115, 0.03, -0.05), (0.022, 0.065, 0.045), 9, 6)
    for name, side, z in (("LegL", -1, -0.12), ("LegR", 1, -0.12), ("LegBL", -1, 0.19), ("LegBR", 1, 0.19)):
        leg = model.node(name, body, (side * 0.095, 0.26, z))
        model.tube(leg, "wood", [(0, 0.02, 0), (0, -0.12, 0), (0, -0.235, 0)], [0.062, 0.052, 0.056], 10)
        model.ellipsoid(leg, "cloth", (0, -0.235, -0.006), (0.06, 0.025, 0.063), 10, 5)
        for toe in (-1, 0, 1):
            model.ellipsoid(leg, "steel", (toe * 0.03, -0.238, -0.057 + abs(toe) * 0.01), (0.012, 0.012, 0.009), 6, 4)
    tail = model.node("Tail", body, (0, 0.38, 0.29))
    model.tube(tail, "wood", [(0, 0, 0), (0, -0.09, 0.045), (0, -0.16, 0.04)], [0.018, 0.011, 0.007], 7)
    model.ellipsoid(tail, "cloth", (0, -0.175, 0.04), (0.016, 0.032, 0.016), 7, 5)


def add_mortar(model: UnitModel) -> None:
    body = model.body
    for side, name in ((-1, "WheelL"), (1, "WheelR")):
        node = model.node(name, body, (side * 0.125, 0.115, -0.01))
        wheel(model, node, side, 0.105, 0.034)
    model.tube(body, "wood", [(-0.13, 0.115, -0.01), (0.13, 0.115, -0.01)], [0.018, 0.018], 8)
    # Carriage beams running back to a spade on the ground.
    for side in (-1, 1):
        model.tube(body, "wood", [(side * 0.07, 0.155, -0.09), (side * 0.075, 0.13, 0.05), (side * 0.035, 0.03, 0.27)], [0.024, 0.024, 0.018], 8)
    model.tube(body, "steel", [(-0.06, 0.02, 0.28), (0.06, 0.02, 0.28)], [(0.03, 0.012), (0.03, 0.012)], 8)
    # Boiler in team colors, with a firebox, a gauge and a stack.
    model.tube(body, "team", [(0, 0.17, 0.05), (0, 0.17, 0.075), (0, 0.17, 0.18), (0, 0.17, 0.205)], [0.045, 0.072, 0.072, 0.04], 16)
    for z in (0.085, 0.165):
        model.tube(body, "accent", [(0, 0.17, z - 0.006), (0, 0.17, z + 0.006)], [0.077, 0.077], 16)
    model.ellipsoid(body, "glow_lamp", (0, 0.158, 0.203), (0.026, 0.024, 0.01), 10, 6)
    model.tube(body, "steel", [(0.035, 0.22, 0.14), (0.035, 0.33, 0.145), (0.035, 0.345, 0.145), (0.035, 0.37, 0.145)], [0.016, 0.015, 0.024, 0.022], 10)
    model.torus(body, "accent", (-0.035, 0.235, 0.125), 0.02, 0.005, 12, 5)
    model.tube(body, "steel", [(-0.05, 0.215, 0.09), (-0.085, 0.24, 0.03), (-0.05, 0.225, -0.03)], [0.008, 0.008, 0.008], 6)
    # The barrel: short, fat, aimed high.
    barrel = model.node("Tool", body, (0, 0.175, 0.0))
    model.ellipsoid(barrel, "steel", (0, -0.01, 0.015), (0.075, 0.07, 0.075), 14, 8)
    model.tube(barrel, "steel", [(0, 0.0, 0.0), (0, 0.075, -0.075), (0, 0.16, -0.16), (0, 0.175, -0.175)], [0.07, 0.062, 0.066, 0.08], 16, False)
    model.tube(barrel, "body", [(0, 0.182, -0.182), (0, 0.06, -0.06)], [0.052, 0.045], 14)
    model.tube(barrel, "team", [(0, 0.055, -0.055), (0, 0.12, -0.12)], [0.0695, 0.0695], 16)
    for t in (0.055, 0.12):
        model.tube(barrel, "accent", [(0, t - 0.006, -t + 0.006), (0, t + 0.006, -t - 0.006)], [0.075, 0.075], 16)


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


BUILDERS = {"prism": add_prism, "mammoth": add_mammoth, "mortar": add_mortar, "treant": add_treant}


def main() -> None:
    for kind, build in BUILDERS.items():
        model = UnitModel(kind)
        build(model)
        model.normalize_height(HEIGHT[kind])
        path = lab.OUT_DIR / f"{kind}.glb"
        path.write_bytes(lab.GLBWriter().write(model))
        stats = lab.validate(path)
        print(f"{kind:10s} {stats['triangles']:4d} tris  h={stats['height']:.3f}  w={stats['width']:.3f}  d={stats['depth']:.3f}")


if __name__ == "__main__":
    main()

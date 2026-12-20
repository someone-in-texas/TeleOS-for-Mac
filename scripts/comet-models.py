"""Model the Comet Run fleet in Blender and photograph its flight poses.

Run from the checkout with blender -b --factory-startup -P scripts/comet-models.py
An optional -- --proof renders a small contact sheet, -- --project also saves an
editable .blend under .build. Use -- --only banks for all racing poses with
their nozzles and trim, or -- --only trim for just the material landmarks
and projection matrices. Blender is an authoring tool only.
"""

import argparse
import json
import random
import subprocess
import sys
from math import cos, pi, sin, tau
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

parser = argparse.ArgumentParser()
parser.add_argument("--proof", action="store_true")
parser.add_argument("--project", action="store_true")
parser.add_argument("--only", nargs="*", help="paint numbers 0..9, banks, trim, debris, magma, items or smoke")
args = parser.parse_args(sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else [])
root = Path(__file__).resolve().parents[1]
work = root / ".build" / "comet-studio"
output = root / "Cartridges" / "CometRun" / "site" / "fleet"
work.mkdir(parents=True, exist_ok=True)
scene = bpy.context.scene
bpy.ops.object.select_all(action="SELECT")
bpy.ops.object.delete(use_global=False)
scene.render.engine = "CYCLES"
scene.cycles.samples = 8 if args.proof else 12
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 2
scene.cycles.diffuse_bounces = 1
scene.cycles.glossy_bounces = 1
scene.cycles.sample_clamp_indirect = 3
scene.cycles.use_adaptive_sampling = True
scene.render.film_transparent = True
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGBA"
scene.render.image_settings.color_depth = "8"
scene.view_settings.view_transform = "Standard"
scene.view_settings.look = "None"
if not scene.world.node_tree:
    scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.34, 0.31, 0.54, 1.0)
scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.63
bpy.ops.object.camera_add(location=(0, 0, 38))
cam = scene.camera = bpy.context.object
cam.data.type = "ORTHO"
scene.render.filepath = str(work / "pose.png")


def rgb(value):
    return tuple((int(value[i : i + 2], 16) / 255) ** 2.2 for i in (0, 2, 4))


def sun(name, direction, strength, tint, radius):
    light = bpy.data.lights.new(name, "SUN")
    light.energy = strength
    light.color = rgb(tint)
    light.angle = radius
    obj = bpy.data.objects.new(name, light)
    scene.collection.objects.link(obj)
    obj.location = Vector(direction) * 8
    obj.rotation_euler = (-Vector(direction)).to_track_quat("-Z", "Y").to_euler()


sun("Sunset", (-0.75, 1.2, 1.1), 3.23, "ffebcd", 0.28)
sun("Bounce", (0.7, -0.18, 0.44), 0.95, "9aafff", 0.5)
sun("Outer rim", (1.1, 0.8, -0.65), 4.4, "ff89ac", 0.22)
sun("Frost", (-1, -0.1, -0.4), 2.3, "70eaff", 0.35)
palette = []


def finish(name, color, metal=0.08, rough=0.4, lit=0.05):
    mat = bpy.data.materials.new(name)
    if not mat.node_tree:
        mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    mat.diffuse_color = (*rgb(color), 1)
    for key, v in (
        ("Base Color", mat.diffuse_color),
        ("Roughness", rough),
        ("Metallic", metal),
        ("Emission Color", mat.diffuse_color),
        ("Emission Strength", lit),
    ):
        bsdf.inputs[key].default_value = v
    palette.append(mat)
    return len(palette) - 1


pearl = finish("Ceramic", "f5f0e6", 0.21, 0.31, 0.14)
silver = finish("Alloy", "94a4ca", 0.43, 0.28, 0.13)
hull = finish("Carbon", "232044", 0.28, 0.35, 0.1)
seam = finish("Intakes", "0a0a27", 0.08, 0.51)
glass = finish("Visor", "14489c", 0.45, 0.16, 0.17)
sky = finish("Sun on visor", "53d9ff", 0.23, 0.18, 0.39)
white = finish("Ion core", "ecffff", 0, 0.3, 2)
cyan = finish("Plasma", "04eaff", 0.1, 0.33, 1.4)
trim = finish("Copper", "ffab43", 0.5, 0.27, 0.22)
paints = [
    finish("Racing lacquer " + c, c, 0.1, 0.275, 0.34)
    for c in [
        "ff6412",
        "00bcff",
        "ee47b6",
        "03d690",
        "fed438",
        "966fff",
        "f1faff",
        "ff4eac",
        "8eff48",
        "ffcb18",
    ]
]
stone = [
    finish("Meteor " + c, c, 0.13, 0.63, 0.2)
    for c in ["2e123e", "54205b", "713172", "913870", "ad4679", "c4537d", "d85d75"]
]
lava = finish("Hot seams", "ff4527", 0.15, 0.39, 0.94)
ember = finish("Furnace", "ffa750", 0.05, 0.38, 1.4)
crust = [
    finish("Obsidian " + c, c, 0.36, 0.44, 0.2) for c in ["1a123a", "321c47", "561838", "72223b", "a82945"]
]
fissure = finish("Magma", "ff3612", 0.06, 0.4, 4.1)
golds = [
    finish("Spinel " + c, c, 0.3, 0.23, v)
    for c, v in [("a13409", 0.36), ("e2730c", 0.56), ("ffad09", 0.7), ("ffdd4f", 0.72), ("fff7ac", 0.95)]
]
items = [finish("Pickup " + c, c, 0.14, 0.29, 1.04) for c in ("ff46ce", "0cdbff", "af70ff", "23ff8d")]

# Geometry is built in aircraft space. +Y is forward, +Z is above the cockpit.
# Keep separate hull, wing, engine and cockpit meshes for editing in Blender.
source = []


def mesh(name, vertices, faces, bevel=0, smooth=False):
    data = bpy.data.meshes.new(name)
    data.from_pydata(vertices, [], [f for f, _ in faces])
    ids = sorted({m for _, m in faces})
    for index in ids:
        data.materials.append(palette[index])
    for poly, (_, mat) in zip(data.polygons, faces):
        poly.material_index = ids.index(mat)
        poly.use_smooth = smooth
    b = bmesh.new()
    b.from_mesh(data)
    bmesh.ops.recalc_face_normals(b, faces=list(b.faces))
    b.to_mesh(data)
    b.free()
    data.update()
    obj = bpy.data.objects.new(name, data)
    scene.collection.objects.link(obj)
    if bevel:
        chamfer = obj.modifiers.new("Light-catching edges", "BEVEL")
        chamfer.width = bevel
        chamfer.segments = 2
        chamfer.limit_method = "ANGLE"
        obj.modifiers.new("Polished faces", "WEIGHTED_NORMAL")
    obj.hide_render = True
    obj.hide_set(True)
    source.append(obj)
    return obj


def band(loops, colors, caps=None):
    n = len(loops[0])
    faces = []
    for j in range(len(loops) - 1):
        for i in range(n):
            a, b = n * j + i, n * j + (i + 1) % n
            mat = colors(j, i) if callable(colors) else colors
            faces.append(([a, b, b + n, a + n], mat))
    if caps:
        faces += [(list(range(n)), caps[0]), (list(range((len(loops) - 1) * n, len(loops) * n)), caps[1])]
    return [v for loop in loops for v in loop], faces


def slab(name, points, extrude, face, edge=None, bevel=0.006):
    second = [tuple(Vector(v) + Vector(extrude)) for v in points]
    mesh(name, *band([points, second], edge if edge is not None else face, (face, face)), bevel)


def ship(paint):
    source.clear()
    sections = [
        # longitude, half width, keel, shoulder and dorsal ridge
        (1.43, 0.017, 0.017, 0.034, 0.048),
        (1.06, 0.114, -0.05, 0.065, 0.141),
        (0.63, 0.21, -0.134, 0.094, 0.199),
        (0.08, 0.326, -0.17, 0.11, 0.214),
        (-0.34, 0.379, -0.172, 0.091, 0.185),
        (-0.71, 0.356, -0.113, 0.06, 0.135),
        (-0.862, 0.169, -0.065, 0.047, 0.096),
    ]
    loft = []
    for y, x, low, mid, peak in sections:
        loft.append(
            [
                (0, y, peak),
                (x * 0.65, y, peak * 0.84),
                (x, y, mid),
                (x * 0.98, y, low * 0.58),
                (x * 0.67, y, low),
                (-x * 0.67, y, low),
                (-x * 0.98, y, low * 0.58),
                (-x, y, mid),
                (-x * 0.65, y, peak * 0.84),
            ]
        )

    def panels(j, i):
        if j == 0:
            return paint
        if i in (2, 6):
            return hull
        if i in (3, 4, 5):
            return silver if j < 3 else hull
        if j > 3 and i in (0, 8):
            return paint
        return pearl

    mesh("Kite • fuselage", *band(loft, panels, (trim, hull)), 0.012)
    # Indigo canopy with a ribbon of sky reflected down the left side.
    canopy = []
    for y, x, base, rise in (
        (0.84, 0.03, 0.167, 0.03),
        (0.53, 0.138, 0.19, 0.111),
        (0.24, 0.168, 0.192, 0.154),
        (0.044, 0.141, 0.197, 0.121),
        (-0.04, 0.102, 0.18, 0.042),
    ):
        canopy.append([(x * cos(i * pi / 6), y, base + rise * sin(i * pi / 6)) for i in range(7)])
    mesh(
        "Cabin",
        *band(
            canopy,
            lambda j, i: sky if i == 4 and j <= 2 else glass if i in (2, 3, 4) and j < 3 else hull,
            (hull, hull),
        ),
        0.007,
    )
    for side in (1, -1):

        def mirror(name, pts, mat, height=0.012, edge=None, bevel=0.005):
            slab(name, [(x * side, y, z) for x, y, z in pts], (0, 0, -height), mat, edge, bevel)

        mirror(
            "Delta",
            [(0.106, 0.875, 0.053), (1.133, -0.68, 0.083), (0.304, -0.638, 0.048), (0.145, -0.47, 0.044)],
            pearl,
            0.081,
            hull,
            0.017,
        )

        # Each decal sits on the same dihedral plane as the wing.
        def decal(name, points, mat):
            mirror(name, [(x, y, 0.055 + x * 0.037) for x, y in points], mat, 0.008, mat, 0.001)

        decal("Outer flash", [(0.464, 0.278), (1.114, -0.669), (0.733, -0.625)], paint)
        decal("Trailing stripe", [(0.503, -0.538), (1.084, -0.66), (0.445, -0.624)], hull)
        decal("Speed line", [(0.375, 0.131), (0.585, -0.356), (0.483, -0.303)], paint)
        decal("Position lamp", [(1, -0.533), (1.094, -0.642), (1.018, -0.625)], white)
        mirror(
            "Intake",
            [
                (0.14, 0.347, 0.117),
                (0.31, 0.048, 0.14),
                (0.452, -0.398, 0.12),
                (0.414, -0.61, 0.108),
                (0.207, -0.414, 0.092),
            ],
            paint,
            0.085,
            hull,
            0.018,
        )
        for k in range(3):
            yy = -0.286 - 0.08 * k
            mirror(
                "Louvre",
                [
                    (0.34, yy, 0.138),
                    (0.41, yy - 0.012, 0.138),
                    (0.42, yy - 0.045, 0.138),
                    (0.35, yy - 0.033, 0.138),
                ],
                seam,
            )
        exhaust = [
            (y, radius, c)
            for y, radius, c in (
                (-0.203, 0.109, pearl),
                (-0.513, 0.202, pearl),
                (-0.619, 0.205, paint),
                (-0.658, 0.207, pearl),
                (-0.759, 0.208, hull),
                (-0.796, 0.201, silver),
                (-0.859, 0.18, hull),
                (-0.898, 0.17, silver),
                (-0.902, 0.142, seam),
                (-0.917, 0.136, cyan),
                (-0.933, 0.099, white),
            )
        ]
        loops = [
            [(side * 0.214 + rad * cos(i * tau / 16), y, -0.006 + rad * sin(i * tau / 16)) for i in range(16)]
            for y, rad, _ in exhaust
        ]
        mesh("Vector turbine", *band(loops, lambda j, i: exhaust[j][2], (hull, white)), 0.005)
    slab(
        "Vertical stabilizer",
        [(-0.027, -0.054, 0.171), (-0.027, -0.662, 0.62), (-0.027, -0.806, 0.644), (-0.027, -0.689, 0.121)],
        (0.054, 0, 0),
        paint,
        hull,
        0.012,
    )
    for side in (1, -1):
        slab(
            "Rudder stripe",
            [(0.029 * side, -0.36, 0.365), (0.029 * side, -0.787, 0.595), (0.029 * side, -0.742, 0.473)],
            (0.003 * side, 0, 0),
            pearl,
            bevel=0,
        )
    return source[:]


def rot(axis, radians):
    return Matrix.Rotation(radians, 4, axis)


def pose(turn, display=False):
    # Roll into a turn, then yaw to follow it. The nose and nacelles follow
    # different arcs. Engine anchors use this exact same transform.
    if display:
        return rot("Z", -0.42) @ rot("X", -0.88) @ rot("Z", -0.61) @ rot("Y", -0.31)
    # Sight along the deck in flight. Keep the display pose above unchanged.
    return rot("X", -1.14 + turn * turn * 0.034) @ rot("Z", -0.26 * turn) @ rot("Y", turn * 0.54)


def clear():
    for o in list(scene.objects):
        if o.type == "MESH":
            bpy.data.objects.remove(o, do_unlink=True)
    source.clear()


def place(model, matrix):
    for part in model:
        obj = part.copy()
        obj.hide_render = False
        scene.collection.objects.link(obj)
        obj.hide_set(False)
        obj.matrix_world = matrix


def tile(model, matrix, slot, columns, rows, scale=1):
    x = (slot % columns) - (columns - 1) / 2
    y = (rows - 1) / 2 - slot // columns
    place(model, Matrix.Translation((x * 2.68, y * 2.68, 0)) @ Matrix.Scale(scale, 4) @ matrix)


def shoot(name, columns, rows, size):
    cam.data.ortho_scale = 2.68 * max(columns, rows)
    scene.render.resolution_x = columns * size
    scene.render.resolution_y = rows * size
    scene.render.filepath = str(work / (name + ".png"))
    bpy.ops.render.render(write_still=True)
    if not args.proof:
        output.mkdir(parents=True, exist_ok=True)
        rendered = scene.render.filepath
        if name == "vapor":
            # Recover straight alpha from the denoised light plate. A black
            # backplate would otherwise cover the HTML sky behind the canvas.
            plumes = str(work / "plumes.png")
            mask = (
                "format=gbrap,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':"
                "a='max(r(X,Y),max(g(X,Y),b(X,Y)))',unpremultiply=inplace=1,format=rgba"
            )
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", rendered, "-vf", mask, plumes], check=True)
            rendered = plumes
        subprocess.run(
            [
                "cwebp",
                "-quiet",
                "-mt",
                "-q",
                "95",
                "-alpha_q",
                "100",
                "-sharp_yuv",
                "-metadata",
                "none",
                rendered,
                "-o",
                str(output / (name + ".webp")),
            ],
            check=True,
        )


def machine_proof():
    clear()
    craft = ship(paints[0])
    for i, angle in enumerate([0, -1, 1]):
        tile(craft, pose(angle), i, 3, 2)
    tile(craft, pose(0, True), 3, 3, 2)
    tile(ship(paints[7]), pose(0, True), 4, 3, 2)
    tile(ship(paints[8]), pose(-0.4), 5, 3, 2)
    shoot("craft", 3, 2, 440)


def meteor(seed, hot=False):
    source.clear()
    rand = random.Random(8654 + seed)
    geo = bmesh.new()
    bmesh.ops.create_icosphere(geo, subdivisions=2, radius=1.0)
    geo.verts.index_update()
    pts = []
    for v in geo.verts:
        pos = v.co * rand.uniform(0.81, 1.08)
        pos.z *= [1, 0.85, 0.94][seed]
        pos.y *= [0.91, 1, 0.8][seed]
        pts.append(pos)
    tris = [tuple(v.index for v in f.verts) for f in geo.faces]
    geo.free()
    rand.shuffle(tris)
    craters = set()
    faces = []
    for idx, tri in enumerate(tris):
        if hot:
            # Each glowing fissure is recessed between rough plates, so the
            # light from the core disappears naturally as a rock rotates.
            center = sum((pts[i] for i in tri), Vector()) / 3
            gap = rand.uniform(0.025, 0.128)
            ridge = rand.uniform(1.008, 1.047)
            plate = []
            for i in tri:
                plate.append(len(pts))
                pts.append((pts[i] * (1 - gap) + center * gap) * ridge)
            for j in range(3):
                fire = rand.choice((fissure, lava, lava, crust[1], ember))
                faces.append(((tri[j - 1], tri[j], plate[j], plate[j - 1]), fire))
            faces.append((plate, rand.choice(crust)))
            continue
        if set(tri).intersection(craters) or len(craters) >= 24:
            faces.append((tri, rand.choice(stone[1:])))
            continue
        craters.update(tri)
        center = sum((pts[i] for i in tri), Vector()) / 3
        old = tri
        # A raised, hot lip and a dark, recessed well. Some are still cooling.
        for layer, (width, height) in enumerate([(0.75, 1.066), (0.62, 1.082), (0.44, 0.877)]):
            loop = []
            for i in tri:
                loop.append(len(pts))
                pts.append(center * height + (pts[i] - center) * width)
            for j in range(3):
                c = (rand.choice(stone[4:]), lava if idx % 3 else stone[5], stone[1])[layer]
                faces.append(((old[j - 1], old[j], loop[j], loop[j - 1]), c))
            old = loop
        faces.append((old, ember if idx % 4 == 1 else stone[0]))
    mesh("Molten meteor" if hot else "Cooling meteor", pts, faces, 0.004 if hot else 0.013)
    return source[:]


def loop(n, r, z, start=0):
    return [(cos(start + i * tau / n) * r, sin(start + i * tau / n) * r, z) for i in range(n)]


def crystal():
    source.clear()
    rows = [loop(6, r, z) for r, z in [(0.034, 1.12), (0.677, 0.11), (0.655, -0.049), (0.032, -1.12)]]
    mesh(
        "Golden prism",
        *band(
            rows,
            lambda j, i: golds[((3, 2, 4, 3, 4, 2), (4,) * 6, (2, 0, 2, 1, 2, 1))[j][i]],
            (white, golds[3]),
        ),
        0.022,
    )
    return source[:]


def hoop():
    source.clear()
    # Sweep a stepped concave cross section around the portal.
    profile = [
        (0.97, -0.11),
        (1.04, -0.089),
        (1.068, -0.028),
        (1.068, 0.059),
        (1.028, 0.112),
        (1.002, 0.124),
        (0.925, 0.124),
        (0.895, 0.097),
        (0.867, 0.077),
        (0.867, -0.056),
        (0.903, -0.102),
        (0.97, -0.11),
    ]
    rings = [loop(72, r, z) for r, z in profile]

    def edging(j, i):
        if i % 12 in (0, 11) and 1 <= j <= 7:
            return golds[0] if j in (3, 5, 7) else golds[2]
        return golds[[0, 1, 1, 2, 4, 2, 3, 4, 1, 0, 1][j]]

    mesh("Checkpoint halo", *band(rings, edging))
    return source[:]


def token(which):
    source.clear()
    hue = items[which]
    rings = [
        loop(32, r, z, pi / 32)
        for r, z in [
            (0.83, -0.185),
            (0.96, -0.135),
            (1.003, -0.067),
            (1.003, 0.07),
            (0.955, 0.13),
            (0.93, 0.155),
            (0.833, 0.155),
            (0.79, 0.107),
            (0.77, 0.058),
        ]
    ]

    def rim(j, i):
        if i % 8 in (0, 7) and j not in (0, 5):
            return silver if j < 4 else white
        return [hull, silver, hue, hull, white, hue, silver, hull][j]

    mesh("Power cell", *band(rings, rim, (seam, seam)), 0.01)
    plus = [
        (-0.195, 0.61),
        (0.195, 0.61),
        (0.195, 0.195),
        (0.61, 0.195),
        (0.61, -0.195),
        (0.195, -0.195),
        (0.195, -0.61),
        (-0.195, -0.61),
        (-0.195, -0.195),
        (-0.61, -0.195),
        (-0.61, 0.195),
        (-0.195, 0.195),
    ]
    star = [
        (sin(i * pi / 5) * (0.35 if i % 2 else 0.69), cos(i * pi / 5) * (0.35 if i % 2 else 0.69))
        for i in range(10)
    ]
    bolt = [
        (0.017, 0.625),
        (-0.51, -0.102),
        (-0.06, -0.102),
        (-0.24, -0.68),
        (0.51, 0.158),
        (0.126, 0.158),
        (0.326, 0.625),
    ]
    magnet = (
        [(-0.535, 0.44)]
        + [(0.535 * cos(i * pi / 16), 0.002 - 0.535 * sin(i * pi / 16)) for i in range(16, -1, -1)]
        + [(0.535, 0.44), (0.22, 0.44)]
    )
    magnet += [(0.22 * cos(i * pi / 16), 0.002 - 0.22 * sin(i * pi / 16)) for i in range(17)] + [(-0.22, 0.44)]
    icon = [star, bolt, magnet, plus][which]
    slab("Signal", [(x, y, 0.27) for x, y in icon], (0, 0, -0.21), hue, silver, 0.029)
    if which == 2:
        for sign in (1, -1):
            slab(
                "Pole",
                [(x * sign, y, 0.28) for x, y in [(0.22, 0.36), (0.22, 0.54), (0.535, 0.54), (0.535, 0.36)]],
                (0, 0, -0.20),
                white,
                silver,
            )
    return source[:]


def gallery():
    clear()
    for n in range(3):
        tile(meteor(n), rot("X", 0.48 * n), n, 5, 2)
    tile(crystal(), rot("X", -1.4) @ rot("Z", 0.49), 3, 5, 2)
    tile(hoop(), rot("X", -0.48), 4, 5, 2)
    for n in range(4):
        tile(token(n), rot("Y", 0.36), 5 + n, 5, 2)
    tile(ship(paints[0]), pose(0, True), 9, 5, 2)
    shoot("models", 5, 2, 320)


def engines(matrix):
    anchors = []
    for x, y, z in ((-0.214, -0.933, -0.006), (0.214, -0.933, -0.006), (0, -1, 0)):
        pt = matrix @ Vector((x, y, z))
        anchors.extend([round(pt.x / 2.68, 5), round(-pt.y / 2.68, 5)])
    return anchors


def export_trim(matrices):
    """Use the same vertices, camera and roll as the Cycles sheets.

    Keep the paths in aircraft space. Canvas mirrors the starboard parts
    and projects them once per pose, for all liveries and light conditions.
    """
    clear()
    model = ship(paints[0])

    def vertices(name):
        part = next(obj for obj in model if obj.name == name)
        return [v.co for v in part.data.vertices]

    def coords(points):
        return [round(value, 5) for point in points for value in point]

    wing = vertices("Delta")
    turbine = vertices("Vector turbine")
    cabin = vertices("Cabin")
    # Stay clear of the fuselage and tips of the chamfers. The front edge
    # sees the sky, the narrow trailing face sees light from the road.
    front = wing[0].lerp(wing[1], 0.19)
    tip = wing[0].lerp(wing[1], 0.978)
    heel = wing[2].lerp(wing[1], 0.165)
    outer = wing[2].lerp(wing[1], 0.97)
    faces = {
        "lacquer": vertices("Outer flash")[:3],
        "edge": [front, tip, tip.lerp(wing[2], 0.037), front.lerp(wing[2], 0.084)],
        "under": [heel, outer, outer + Vector((0, 0, -0.068)), heel + Vector((0, 0, -0.068))],
        # Walk the upper half of the alloy band between turbine rings 5 and 6.
        "alloy": turbine[81:88] + turbine[97:104][::-1],
        # Crown of the windshield, leaving the original blue strip visible.
        "visor": [cabin[i] for i in (3, 9, 16, 23, 25, 18, 11)],
    }
    projections = [
        [round(m[row][i] * sign / 2.68, 6) for row, sign in ((0, 1), (1, -1)) for i in range(3)]
        for m in matrices
    ]
    (output / "trim.js").write_text(
        "// Aircraft-space material paths and orthographic poses from scripts/comet-models.py.\n"
        "const CometTrim = {\n"
        + "".join(f"  {k}: {json.dumps(coords(points))},\n" for k, points in faces.items())
        + "  poses: [\n    " + ",\n    ".join(map(json.dumps, projections)) + "\n  ]\n}\n"
    )


def selected(name):
    return not args.only or str(name) in args.only


def flight_sheets():
    output.mkdir(parents=True, exist_ok=True)
    banks = [pose(i / 12 - 1) for i in range(25)]
    hero = pose(0, True)
    if selected("trim") or selected("banks"):
        export_trim(banks + [hero])
        if args.only == ["trim"]:
            return
    anchors = [engines(m) for m in banks + [hero]]
    (output / "ports.js").write_text(
        "// Projected nozzle positions and exhaust vector, generated in Blender.\n"
        "const CometPorts = [\n  " + ",\n  ".join(map(json.dumps, anchors)) + "\n]\n"
    )
    for n, paint in enumerate(paints):
        if not (selected(n) or selected("banks")):
            continue
        clear()
        craft = ship(paint)
        for i, frame in enumerate(banks):
            tile(craft, frame, i, 5, 5)
        shoot("bank-" + str(n), 5, 5, 320)
        if n < 7 and selected(n):
            clear()
            tile(ship(paint), hero, 0, 1, 1)
            shoot("display-" + str(n), 1, 1, 1024 if not n else 1280)
    for name in ("debris", "magma"):
        if not selected(name):
            continue
        clear()
        hot = name == "magma"
        rows = 6 if hot else 8
        for n in range(3):
            rock = meteor(n, hot)
            axis = Vector([(0.33, 0.81, -0.21), (0.41, -0.326, 0.53), (-0.71, 0.624, 0.796)][n])
            for f in range(32):
                tile(rock, Matrix.Rotation(tau * f / 32, 4, axis), n * 32 + f, 16, rows)
        if hot:
            shoot(name, 16, rows, 224)
            continue
        gem = crystal()
        for f in range(32):
            # A half turn is a full optical cycle for the opposing facets.
            tile(gem, rot("X", -1.4) @ rot("Z", pi * f / 32), 96 + f, 16, 8)
        shoot("debris", 16, 8, 224)
    if selected("items"):
        clear()
        for n in range(4):
            chip = token(n)
            for i in range(16):
                a = i / 15 - 0.5
                tile(chip, rot("X", -0.16) @ rot("Y", a * 1.08), n * 16 + i, 8, 10)
        portal = hoop()
        for i in range(16):
            tile(portal, rot("X", -0.52) @ rot("Z", pi * i / 48), 64 + i, 8, 10)
        shoot("items", 8, 10, 256)


def clouds():
    # Ray-march a bank of small, turbulent volumes under the same lights as
    # the ships. Each world has a different scattering spectrum.
    clear()
    scene.cycles.samples = 12 if args.proof else 48
    # Black plate for additive compositing. Denoise radiance rather than
    # retaining the stochastic alpha samples around the vapor silhouette.
    scene.render.film_transparent = False
    scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0
    scene.cycles.volume_bounces = 2
    for i, color in enumerate(("ffac75", "69eeff", "ff76ed", "7dffb5", "ff8152")):
        for k in range(4):
            mat = bpy.data.materials.new("Vapor " + color)
            if not mat.node_tree:
                mat.use_nodes = True
            tree = mat.node_tree
            tree.nodes.clear()
            node, link = tree.nodes.new, tree.links.new
            out = node("ShaderNodeOutputMaterial")
            scatter = node("ShaderNodeVolumeScatter")
            scatter.inputs["Color"].default_value = (*rgb(color), 1)
            scatter.inputs["Anisotropy"].default_value = 0.23
            coord = node("ShaderNodeTexCoord").outputs["Generated"]
            distance = node("ShaderNodeVectorMath")
            distance.operation = "DISTANCE"
            link(coord, distance.inputs[0])
            distance.inputs[1].default_value = (0.5, 0.5, 0.5)
            noise = node("ShaderNodeTexNoise")
            noise.noise_dimensions = "4D"
            noise.inputs["Scale"].default_value = 3.2
            noise.inputs["Distortion"].default_value = 0.34
            noise.inputs["Detail"].default_value = 4
            noise.inputs["W"].default_value = 13.24 + k * 3.69
            link(coord, noise.inputs["Vector"])

            def op(mode, a, b):
                f = node("ShaderNodeMath")
                f.operation = mode
                for j, val in enumerate((a, b)):
                    if isinstance(val, float):
                        f.inputs[j].default_value = val
                    else:
                        link(val, f.inputs[j])
                return f.outputs[0]

            puff = op("MAXIMUM", 0.0, op("SUBTRACT", noise.outputs["Fac"], 0.488))
            edge = op("MAXIMUM", 0.0, op("SUBTRACT", 0.476, distance.outputs["Value"]))
            density = op("MULTIPLY", op("MULTIPLY", puff, edge), 60.0)
            link(density, scatter.inputs["Density"])
            link(scatter.outputs["Volume"], out.inputs["Volume"])
            bpy.ops.mesh.primitive_cube_add(size=2.68, location=((k - 1.5) * 2.68, (2 - i) * 2.68, 0))
            bpy.context.object.data.materials.append(mat)
    shoot("vapor", 4, 5, 120 if args.proof else 192)


if args.proof or args.project:
    if not args.only:
        machine_proof()
        gallery()
    if args.project:
        bpy.ops.wm.save_as_mainfile(filepath=str(work / "Comet Run.blend"), compress=True)
if not args.proof and args.only != ["smoke"]:
    flight_sheets()
if selected("smoke"):
    clouds()

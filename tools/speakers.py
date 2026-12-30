# Models and renders the speakers that the PodLine menu shows. Everything is built from numbers: no photos, no Apple files.
# Sizes come from the public spec sheets, outlines were measured on product photos.
# All speakers stand on the same floor in front of the same camera, so their pictures can be put together in real scale.
#   blender -b --factory-startup -P tools/speakers.py -- <mini|homepod|homeview> <on|off|shadow|light|light0|light1|light2|glass> <file.png> [size] [samples] [color]
# The app paints the light itself, in any colours. For that it needs two more pictures of a model:
#   light: only what the screen of HomeView gives, everything else is dark. Red, green and blue are the shares of the first, second and third colour.
#   light0, light1, light2: the same for the lamp of a HomePod, in nine zones, three in each picture.
#   glass: only the lit glass without its light, or the words and buttons on the screen. Everything else is transparent.
import math, os, sys
import bpy
import numpy as np
from mathutils import Matrix, Vector

arg = sys.argv[sys.argv.index("--") + 1:]
model, look, path = arg[0], arg[1], arg[2]
part = int(look[5:]) if look[:5] == "light" and look[5:] else 0; look = "light" if look[:5] == "light" else look
lit, size, samples = look in ("on", "light", "glass"), int(arg[3]) if len(arg) > 3 else 1400, int(arg[4]) if len(arg) > 4 else 96
color = arg[5] if len(arg) > 5 else "white"
# Colours of the cords, of the finer layer under them and of the glass (linear RGB). The metal of HomeView has only one.
COLORS = {"white": ((0.93, 0.93, 0.935), (0.44, 0.44, 0.455), (0.80, 0.80, 0.81)), "gray": ((0.115, 0.116, 0.122), (0.014, 0.014, 0.015), (0.03, 0.03, 0.032)),
          "midnight": ((0.050, 0.053, 0.064), (0.007, 0.007, 0.009), (0.02, 0.02, 0.024)), "yellow": ((0.93, 0.56, 0.075), (0.46, 0.22, 0.018), (0.85, 0.74, 0.50)),
          "orange": ((0.93, 0.150, 0.082), (0.40, 0.040, 0.020), (0.85, 0.52, 0.45)), "blue": ((0.034, 0.128, 0.260), (0.005, 0.020, 0.045), (0.42, 0.55, 0.66)),
          "green": ((0.080, 0.270, 0.145), (0.008, 0.040, 0.075), (0.55, 0.70, 0.62)), "navy": ((0.078, 0.170, 0.380), (0.003, 0.075, 0.060), (0.62, 0.70, 0.82)),
          "pink": ((0.85, 0.62, 0.65), (0.50, 0.125, 0.070), (0.84, 0.76, 0.77))}
METAL = {"white": (0.80, 0.80, 0.81), "gray": (0.23, 0.23, 0.25), "starlight": (0.78, 0.70, 0.60), "pink": (0.80, 0.57, 0.55)}[color if model == "homeview" else "white"]
YARN, UNDER, GLASS = COLORS[color if model != "homeview" else "white"]
FRAME = 260                                        # the picture covers 260 x 260 mm, its centre is 84 mm above the floor
MM = 0.1                                           # 1 Blender unit = 1 cm

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def material(name, color, rough=0.5, metal=0.0, coat=0.0, **extra):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1); b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal; b.inputs["Coat Weight"].default_value = coat; b.inputs["Coat Roughness"].default_value = 0.04
    for k, v in extra.items(): b.inputs[k.replace("_", " ")].default_value = v
    return m, m.node_tree, b


def add(name, verts, faces, mat, uvs=None, smooth=True):
    me = bpy.data.meshes.new(name); me.from_pydata(verts, [], faces); me.update()
    if uvs is not None:
        layer = me.uv_layers.new(name="UV"); idx = np.empty(len(me.loops), dtype=np.int32); me.loops.foreach_get("vertex_index", idx)
        layer.data.foreach_set("uv", np.asarray(uvs, dtype=np.float32)[idx].ravel())
    if smooth: me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    ob = bpy.data.objects.new(name, me); me.materials.append(mat); scene.collection.objects.link(ob); return ob


def revolve(name, prof, mat, n=256, u=1.0, v=None):
    """Turns a list of (radius, height) in mm around the vertical axis."""
    prof = np.asarray(prof, float); s = np.r_[0, np.cumsum(np.hypot(*np.diff(prof, axis=0).T))] if v is None else np.asarray(v, float)
    a = np.linspace(0, 2 * np.pi, n + 1); vs, uv, fs = [], [], []
    for (r, z), t in zip(prof, s):
        for q in a: vs.append((r * math.cos(q) * MM, r * math.sin(q) * MM, z * MM)); uv.append((q / (2 * np.pi) * u, t))
    w = n + 1
    for j in range(len(prof) - 1):
        for i in range(n): fs.append((j * w + i, j * w + i + 1, (j + 1) * w + i + 1, (j + 1) * w + i))
    return add(name, vs, fs, mat, uv)


def resample(points, step):
    p = np.asarray(points, float); s = np.r_[0, np.cumsum(np.hypot(*np.diff(p, axis=0).T))]; n = max(2, int(s[-1] / step))
    t = np.linspace(0, s[-1], n + 1); return np.c_[np.interp(t, s, p[:, 0]), np.interp(t, s, p[:, 1])], t


def smooth_path(points, per=24):
    p = np.asarray(points, float); p = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]]); out = []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1:i + 3]; k = [0.0]
        for q, w in ((a, b), (b, c), (c, d)): k.append(k[-1] + max(1e-6, np.linalg.norm(w - q)) ** 0.5)       # centripetal: no overshoot
        for t in np.linspace(k[1], k[2], per, endpoint=False):
            A1 = (k[1] - t) / (k[1] - k[0]) * a + (t - k[0]) / (k[1] - k[0]) * b; A2 = (k[2] - t) / (k[2] - k[1]) * b + (t - k[1]) / (k[2] - k[1]) * c
            A3 = (k[3] - t) / (k[3] - k[2]) * c + (t - k[2]) / (k[3] - k[2]) * d
            B1 = (k[2] - t) / (k[2] - k[0]) * A1 + (t - k[0]) / (k[2] - k[0]) * A2; B2 = (k[3] - t) / (k[3] - k[1]) * A2 + (t - k[1]) / (k[3] - k[1]) * A3
            out.append((k[2] - t) / (k[2] - k[1]) * B1 + (t - k[1]) / (k[2] - k[1]) * B2)
    out.append(p[-2]); return np.array(out)


def picture(name, rgb):
    h, w, _ = rgb.shape; im = bpy.data.images.new(name, w, h, float_buffer=True); im.colorspace_settings.name = "Linear Rec.709"
    im.pixels.foreach_set(np.dstack([rgb, np.ones((h, w))]).astype(np.float32).ravel()); im.pack(); return im


def fabric(outline, cords, cell, thick, gap):
    """Two families of cords cross over a finer knitted layer, the way the real 3D mesh looks."""
    path, s = resample(outline, 0.7); d = np.gradient(path, axis=0); d /= np.linalg.norm(d, axis=1)[:, None]; normal = np.c_[d[:, 1], -d[:, 0]]
    yarn, tree, b = material("yarn", YARN, 0.85, Sheen_Weight=0.35 * max(YARN))
    noise = tree.nodes.new("ShaderNodeTexNoise"); noise.inputs["Scale"].default_value = 45; noise.inputs["Detail"].default_value = 4
    bump = tree.nodes.new("ShaderNodeBump"); bump.inputs["Strength"].default_value = 0.35; bump.inputs["Distance"].default_value = 0.01
    tree.links.new(noise.outputs["Fac"], bump.inputs["Height"]); tree.links.new(bump.outputs["Normal"], b.inputs["Normal"])
    curve = bpy.data.curves.new("cords", "CURVE"); curve.dimensions = "3D"; curve.bevel_depth = thick / 2 * MM; curve.bevel_resolution = 3; curve.materials.append(yarn)
    line = path - normal * (thick / 2)
    for sign in (1, -1):
        for k in range(cords):
            a = 2 * np.pi / cords * (k + sign * s / cell); co = np.c_[line[:, 0] * np.cos(a), line[:, 0] * np.sin(a), line[:, 1]] * MM
            sp = curve.splines.new("POLY"); sp.points.add(len(co) - 1); sp.points.foreach_set("co", np.c_[co, np.ones(len(co))].astype(np.float32).ravel())
    scene.collection.objects.link(bpy.data.objects.new("cords", curve))
    under, tree, b = material("under", (0.5, 0.5, 0.52), 0.95)
    uv = tree.nodes.new("ShaderNodeUVMap"); holes = tree.nodes.new("ShaderNodeTexVoronoi"); holes.inputs["Scale"].default_value = 3.2; holes.inputs["Randomness"].default_value = 0.45
    ramp = tree.nodes.new("ShaderNodeValToRGB"); ramp.color_ramp.elements[0].position = 0.10; ramp.color_ramp.elements[0].color = (*(v * 0.2 for v in UNDER), 1)
    ramp.color_ramp.elements[1].position = 0.34; ramp.color_ramp.elements[1].color = (*UNDER, 1)
    tree.links.new(uv.outputs["UV"], holes.inputs["Vector"]); tree.links.new(holes.outputs["Distance"], ramp.inputs["Fac"]); tree.links.new(ramp.outputs["Color"], b.inputs["Base Color"])
    revolve("under", path - normal * (thick + gap), under, n=360, u=cords, v=s / cell)


def glow(n=512):
    """Light under the top glass while sound is playing."""
    y, x = np.mgrid[1:-1:n * 1j, -1:1:n * 1j]; rgb = np.zeros((n, n, 3)); weight = np.zeros((n, n))
    for cx, cy, c, w in ((-0.62, -0.10, (0.10, 0.62, 1.0), 0.42), (-0.25, 0.62, (0.62, 0.30, 1.0), 0.42), (0.40, 0.55, (1.0, 0.32, 0.72), 0.40),
                         (0.66, -0.15, (1.0, 0.50, 0.22), 0.42), (0.10, -0.66, (1.0, 0.72, 0.38), 0.42), (0.0, 0.0, (1.0, 0.96, 0.98), 0.42)):
        g = np.exp(-((x - cx) ** 2 + (y - cy) ** 2) / w ** 2); rgb += g[..., None] * np.array(c); weight += g
    r = np.hypot(x, y); return rgb / weight[..., None] * (0.25 + 0.75 * np.clip((1.02 - r) / 0.25, 0, 1))[..., None]


def shares(t):
    """How much of the first, second and third colour there is at t from 0 to 1."""
    w = np.dstack([np.exp(-((t - at) / 0.30) ** 2) for at in (0.05, 0.5, 0.95)]); return w / w.sum(2, keepdims=True)


def lamp(part, n=512):
    """The light of a HomePod in nine soft zones, the middle and eight around it, three in each picture. The app gives every zone its own colour, many times a second.
    The fall of the brightness towards the edge was measured on a video of a real HomePod mini."""
    y, x = np.mgrid[1:-1:n * 1j, -1:1:n * 1j]; at = [(0, 0)] + [(0.62 * math.cos(k * math.pi / 4), 0.62 * math.sin(k * math.pi / 4)) for k in range(8)]
    w = np.dstack([np.exp(-((x - cx) ** 2 + (y - cy) ** 2) / 0.36 ** 2) for cx, cy in at]); w /= w.sum(2, keepdims=True)
    high = np.interp(np.hypot(x, y), np.r_[0, np.arange(0.05, 1, 0.1), 1], [1, 1, 0.98, 0.94, 0.89, 0.80, 0.70, 0.57, 0.42, 0.27, 0.17, 0.14])
    return w[..., 3 * part:3 * part + 3] * high[..., None]


def top_glass(radius, z, mark):
    m, tree, b = material("glass", GLASS, 0.12, coat=1.0)
    if lit:
        tex = tree.nodes.new("ShaderNodeTexImage"); tex.image = picture("glow", (lamp(part) if look == "light" else glow())[::-1]); co = tree.nodes.new("ShaderNodeUVMap")
        tree.links.new(co.outputs["UV"], tex.inputs["Vector"]); tree.links.new(tex.outputs["Color"], b.inputs["Emission Color"]); b.inputs["Emission Strength"].default_value = {"light": 1.0, "glass": 0.0}.get(look, 0.95)
        b.inputs["Base Color"].default_value = (0.12, 0.12, 0.12, 1)
        if look == "glass": b.inputs["Base Color"].default_value = (0.015, 0.015, 0.015, 1); b.inputs["Coat Weight"].default_value = 0.4; b.inputs["Specular IOR Level"].default_value = 0.2      # the eye gets used to the lamp
    vs, uv, fs, n, rings = [], [], [], 128, 24
    for j in range(rings + 1):
        q = j / rings; r = radius * q
        for i in range(n):
            a = 2 * np.pi * i / n; vs.append((r * math.cos(a) * MM, r * math.sin(a) * MM, (z - 0.9 * q ** 4) * MM)); uv.append((0.5 + q / 2 * math.cos(a), 0.5 + q / 2 * math.sin(a)))
    for j in range(rings):
        for i in range(n): k = (i + 1) % n; fs.append((j * n + i, (j + 1) * n + i, (j + 1) * n + k, j * n + k))
    add("glass", vs, fs, m, uv)
    if lit:                                        # volume marks
        ink, _, _ = material("ink", (0.25, 0.25, 0.28), 0.5); x, half, w = 0.54 * radius, mark / 2, 0.22
        for cx, dx, dy in ((-x, half, w), (x, half, w), (x, w, half)):
            add("mark", [((cx + sx * dx) * MM, sy * dy * MM, (z + 0.03) * MM) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))], [(0, 1, 2, 3)], ink)


def foot(r, h):
    m, _, _ = material("foot", tuple(v * 0.86 for v in YARN), 0.35); revolve("foot", [(0, 0), (r - 1.6, 0), (r - 0.5, 0.4), (r, 1.4), (r, h), (0, h)], m)


def mini():
    R, zc, top, rho = 48.95, 45.0, 84.3, 3.0       # the body is a sphere; a small roll joins it to the recessed glass
    zr = top - rho; rr = math.sqrt((R - rho) ** 2 - (zr - zc) ** 2); start, end = -math.acos(22.6 / R), math.atan2(zr - zc, rr)
    side = [(R * math.cos(a), zc + R * math.sin(a)) for a in np.linspace(start, end, 160)]
    roll = [(rr + rho * math.cos(a), zr + rho * math.sin(a)) for a in np.linspace(end, math.pi * 1.05, 40)[1:]]
    fabric(side + roll + [(rr - rho, zr - 3)], CORDS["mini"][0], CORDS["mini"][1], 0.60, 0.50); top_glass(rr - rho - 0.1, zr - 0.6, 5.6); foot(21.8, 4)


def homepod():
    outline = [(43.5, 1.6), (48.5, 3.2), (54.3, 5.9), (59.1, 8.9), (62.3, 12), (64.6, 15.1), (66.2, 18.2), (67.5, 21.3), (69.1, 27.6), (70.2, 35), (70.8, 45), (71, 60), (71, 84),
               (71, 108), (70.7, 122), (70.1, 133), (69.4, 140), (68.4, 145), (66.8, 149.3), (65.2, 152.4), (63, 155.5), (60.1, 158.7), (55.9, 161.9), (51, 164.9), (47.5, 166.7), (44.6, 167.7),
               (42.4, 167.4), (40.7, 166), (39.9, 164), (39.7, 161.5)]
    fabric(smooth_path(outline), CORDS["homepod"][0], CORDS["homepod"][1], 0.62, 0.5); top_glass(39.6, 164.4, 7.5); foot(42.5, 4)


CORDS = {"mini": (100, 3.12), "homepod": (140, 3.08)}   # cords in each direction, height of one cell in mm


def rounded_square(half, radius, n=40, power=2.6):
    """Square with continuous corners."""
    pts = []
    for q in range(4):
        for t in np.linspace(0, np.pi / 2, n, endpoint=False):
            x, y = half - radius + radius * math.cos(t) ** (2 / power), half - radius + radius * math.sin(t) ** (2 / power)
            for _ in range(q): x, y = -y, x
            pts.append((x, y))
    return pts


def slab(name, layers, mat, close_back=True):
    """Stack of outlines (points, depth); the last one is closed as the front face."""
    n = len(layers[0][0]); vs = [(x * MM, y * MM, d * MM) for pts, d in layers for x, y in pts]
    fs = [(j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i) for j in range(len(layers) - 1) for i in range(n)]
    fs.append(tuple(range((len(layers) - 1) * n, len(layers) * n)))
    if close_back: fs.append(tuple(reversed(range(n))))
    ob = add(name, vs, fs, mat); return ob


def wallpaper(n=700):
    """The screen glows in the same colours as the top of the other speakers."""
    y, x = np.mgrid[1:-1:n * 1j, -1:1:n * 1j]; rgb = np.zeros((n, n, 3)); weight = np.zeros((n, n)) + 1e-6
    for cx, cy, c, w in ((-0.95, 0.35, (0.06, 0.42, 1.0), 0.75), (-0.35, 1.0, (0.40, 0.16, 0.95), 0.75), (0.75, 0.85, (0.95, 0.16, 0.62), 0.75), (1.0, -0.35, (1.0, 0.34, 0.16), 0.75),
                         (0.15, -1.0, (1.0, 0.60, 0.22), 0.75), (-0.85, -0.75, (0.16, 0.66, 0.92), 0.7), (0.0, 0.0, (1.0, 0.80, 0.90), 0.55)):
        g = np.exp(-((x - cx) ** 2 + (y - cy) ** 2) / w ** 2); rgb += g[..., None] * np.array(c); weight += g
    return rgb / weight[..., None]


COVER = (0, 15.5, 37)                              # middle and half of the side of the cover on the screen, mm


def player(half, n=900):
    """The cover of the song and its colours, dark and blurred, behind it."""
    y, x = np.mgrid[half:-half:n * 1j, -half:half:n * 1j]; cx, cy, h = COVER; r = 3.5
    d = np.hypot(np.maximum(np.abs(x - cx) - h + r, 0), np.maximum(np.abs(y - cy) - h + r, 0)) - r; cover = np.clip(0.5 - d / (2 * half / n), 0, 1)
    near = shares(np.clip(((x - cx) + (y - cy)) / (4 * h) + 0.5, 0, 1)); far = shares(np.clip((x + y) / (5.2 * half) + 0.5, 0, 1)) * (0.13 - 0.09 * np.clip((half * 0.5 - y) / (1.5 * half), 0, 1))[..., None]
    return near * cover[..., None] + far * (1 - cover)[..., None]


def controls(depth):
    """The title, the progress and the buttons, like on the real screen. Returns objects with their places."""
    def ink(name, v):
        m, _, b = material(name, (0.003, 0.003, 0.004), 0.3, Specular_IOR_Level=0.12); b.inputs["Emission Color"].default_value = (1, 1, 1, 1); b.inputs["Emission Strength"].default_value = v if look == "glass" else 0; return m
    white, gray = ink("white", 0.85), ink("gray", 0.22); cx, cy, h = COVER; parts = []
    def shape(points, m): parts.append((add("ui", [(x * MM, y * MM, depth * MM) for x, y in points], [tuple(range(len(points)))], m, smooth=False), Matrix.Identity(4)))
    def bar(x0, x1, y, t, m): shape([(x0, y - t), (x1, y - t), (x1, y + t), (x0, y + t)], m)
    for text, size, y, m in (("Mac", 8.2, cy - h - 9.4, white), ("PodLine", 6.2, cy - h - 16.2, ink("name", 0.40))):
        c = bpy.data.curves.new("text", "FONT"); c.body = text; c.size = size * MM; o = bpy.data.objects.new("text", c); c.materials.append(m); scene.collection.objects.link(o)
        parts.append((o, Matrix.Translation(Vector(((cx - h) * MM, y * MM, depth * MM)))))
    y = cy - h - 21; bar(-h, h * 0.2, y, 0.65, white); bar(h * 0.2, h, y, 0.65, gray); y -= 9
    for x in (-2.6, 2.6): bar(x - 1.3, x + 1.3, y, 4.2, white)
    for s in (-1, 1):
        for x in (15.5, 21.0): shape([(s * x, y - 3.4), (s * (x + 5.5), y), (s * x, y + 3.4)][::s], white)
    return parts


def homeview():
    alu, tree, b = material("aluminium", METAL, 0.34, metal=1.0)
    r, pitch, row = 42.0, 1.97, 1.8
    n = int(round(2 * np.pi * r / pitch)); yy, xx = np.mgrid[0:1:256j, 0:1:128j]; dot = np.zeros((256, 128))
    for cx, cy in ((0.5, 0.25), (0, 0.75), (1, 0.75)): dot = np.maximum(dot, np.clip((0.72 - np.hypot((xx - cx) * pitch, (yy - cy) * 2 * row)) / 0.10, 0, 1))
    tile = picture("holes", np.repeat(dot[..., None], 3, 2)); mesh, tree, b = material("grille", METAL, 0.34, metal=1.0)
    tex = tree.nodes.new("ShaderNodeTexImage"); tex.image = tile; uv = tree.nodes.new("ShaderNodeUVMap"); tree.links.new(uv.outputs["UV"], tex.inputs["Vector"])
    mix = tree.nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"; mix.inputs[6].default_value = (*METAL, 1); mix.inputs[7].default_value = (0.03, 0.03, 0.035, 1)
    tree.links.new(tex.outputs["Color"], mix.inputs[0]); tree.links.new(mix.outputs[2], b.inputs["Base Color"])
    inv = tree.nodes.new("ShaderNodeMath"); inv.operation = "SUBTRACT"; inv.inputs[0].default_value = 1; tree.links.new(tex.outputs["Color"], inv.inputs[1]); tree.links.new(inv.outputs[0], b.inputs["Metallic"])
    revolve("grille", [(r, 4.6), (r, 4.6 + row * 13)], mesh, u=n, v=[0, 6.5])
    lower = [(38.0, 1.6)] + [(r - 3 + 3 * math.sin(a), 4.6 - 3 * math.cos(a)) for a in np.linspace(0, np.pi / 2, 12)]
    revolve("edge", lower, alu); revolve("dome", [(r, 4.6 + row * 13), (r, 50)] + [(r * math.cos(a), 50 + r * math.sin(a)) for a in np.linspace(0, np.pi / 2, 64)[1:]], alu)
    plastic, _, _ = material("base", tuple(v * 0.87 for v in METAL), 0.5); revolve("base", [(0, 0), (37.4, 0), (37.9, 0.5), (37.9, 1.7), (0, 1.7)], plastic)
    side, corner, deep, tilt = 72.75, 31, 9.8, math.radians(17)
    outer = lambda inset: rounded_square(side - inset, corner - inset)
    parts = [slab("body", [(outer(1.0), 0), (outer(0.3), 0.3), (outer(0), 1.0), (outer(0), deep - 0.9), (outer(0.3), deep - 0.25), (outer(0.9), deep)], alu)]
    black, _, _ = material("bezel", (0.003, 0.003, 0.004), 0.3, Specular_IOR_Level=0.12); parts.append(slab("bezel", [(outer(1.8), deep), (outer(1.9), deep + 0.12)], black, False))
    view, tree, b = material("screen", (0.003, 0.003, 0.004), 0.3, Specular_IOR_Level=0.12); half = side - 10.1
    if lit:
        tex = tree.nodes.new("ShaderNodeTexImage"); tex.image = picture("wallpaper", (player(half) if look == "light" else wallpaper())[::-1]); uv = tree.nodes.new("ShaderNodeUVMap")
        tree.links.new(uv.outputs["UV"], tex.inputs["Vector"]); tree.links.new(tex.outputs["Color"], b.inputs["Emission Color"]); b.inputs["Emission Strength"].default_value = {"light": 1.0, "glass": 0.0}.get(look, 0.9)
    pts = rounded_square(half, corner - 10.1); parts.append(add("screen", [(x * MM, y * MM, (deep + 0.2) * MM) for x, y in pts], [tuple(range(len(pts)))], view, [((x / half + 1) / 2, (y / half + 1) / 2) for x, y in pts], False))
    lens, _, _ = material("lens", (0.02, 0.02, 0.05), 0.05, coat=1.0); parts.append(slab("lens", [([(1.7 * math.cos(a), 67.6 + 1.7 * math.sin(a)) for a in np.linspace(0, 2 * np.pi, 32, endpoint=False)], deep + 0.14), ([(1.6 * math.cos(a), 67.6 + 1.6 * math.sin(a)) for a in np.linspace(0, 2 * np.pi, 32, endpoint=False)], deep + 0.2)], lens, False))
    chrome, _, _ = material("chrome", (0.75, 0.75, 0.76), 0.08, metal=1.0); neck = revolve("neck", [(9, -26), (9, 0.2)], chrome, n=96); neck.data.transform(Matrix.Identity(4)); parts.append(neck)
    # local x: right, y: up, z: towards the viewer -> world: front is -Y
    turn = Matrix.Rotation(math.radians(90), 4, "X"); lean = Matrix.Rotation(-tilt, 4, "X")
    for p, at in [(p, Matrix.Identity(4)) for p in parts] + (controls(deep + 0.26) if look in ("light", "glass") else []): p.matrix_world = Matrix.Translation(Vector((0, -46 * MM, 101 * MM))) @ lean @ turn @ at


def area(name, at, size_x, size_y, power, color=(1, 1, 1), target=(0, 0, 4)):
    l = bpy.data.lights.new(name, "AREA"); l.shape = "RECTANGLE"; l.size, l.size_y, l.energy, l.color = size_x, size_y, power, color
    o = bpy.data.objects.new(name, l); o.location = at; o.rotation_euler = (Vector(target) - Vector(at)).to_track_quat("-Z", "Y").to_euler(); scene.collection.objects.link(o)
    o.visible_camera = False


{"mini": mini, "homepod": homepod, "homeview": homeview}[model]()
speaker = [o for o in scene.objects if o.type in ("MESH", "CURVE", "FONT")]
paper, _, _ = material("paper", (0.82, 0.82, 0.83), 0.9); far = 400
floor = add("floor", [(-far, -far, 0), (far, -far, 0), (far, far, 0), (-far, far, 0)], [(0, 1, 2, 3)], paper, smooth=False)
if look == "shadow":                               # only the shadow on the floor, as a transparent picture
    floor.is_shadow_catcher = True
    for o in speaker: o.visible_camera = False
else: floor.visible_camera = False                 # the floor still reflects light on the speaker
if look == "glass":
    for o in speaker: o.is_holdout = o.name.split(".")[0] not in ("glass", "mark", "ui", "text")

goal = (0, 0, 7)
area("top", (-8, 2, 62), 46, 40, 15500, target=goal)
area("left", (-58, -16, 24), 16, 52, 7600, target=goal)
area("right", (58, -10, 24), 16, 52, 6200, target=goal)
area("front", (-14, -84, 30), 50, 40, 3600, target=goal)
world = bpy.data.worlds.new("w"); scene.world = world; world.use_nodes = True; b = world.node_tree.nodes["Background"]; b.inputs[0].default_value = (0.78, 0.79, 0.81, 1); b.inputs[1].default_value = 0.32
turn = {"homeview": 33}.get(model, 0)              # the speaker turns, the camera and the light stay
if turn:
    spin = Matrix.Rotation(math.radians(turn), 4, "Z")
    for o in speaker: o.matrix_world = spin @ o.matrix_world

mid, lift, away = Vector((0, 0, 84 * MM)), math.radians(13), 120
eye = mid + Vector((0, -math.cos(lift), math.sin(lift))) * away
cam = bpy.data.cameras.new("cam"); cam.lens_unit = "FOV"; cam.angle = 2 * math.atan(FRAME / 2 * MM / away); cam.clip_end = 2000; co = bpy.data.objects.new("cam", cam); co.location = eye
co.rotation_euler = (mid - eye).to_track_quat("-Z", "Y").to_euler(); scene.collection.objects.link(co); scene.camera = co

if look == "light":                                # nothing but the lamp
    for o in [o for o in scene.objects if o.type == "LIGHT"]: bpy.data.objects.remove(o)
    b.inputs[1].default_value = 0; os.environ["EV"] = "0"
scene.render.engine = "CYCLES"; scene.render.film_transparent = True; scene.render.resolution_x = scene.render.resolution_y = size; scene.render.resolution_percentage = 100
scene.view_settings.view_transform = "Standard"; scene.view_settings.exposure = float(os.environ.get("EV", {"homeview": 0.15}.get(model, 0.55))); scene.render.image_settings.file_format = "PNG"; scene.render.image_settings.color_mode = "RGBA"; scene.render.filepath = path
c = scene.cycles; c.samples = samples; c.use_denoising = True; c.max_bounces = 6
c.device = "CPU"; scene.render.threads_mode = "FIXED"; scene.render.threads = 5
if os.environ.get("GPU"):                          # same picture, but one render takes 6 GB of memory instead of 1 GB
    p = bpy.context.preferences.addons["cycles"].preferences; p.compute_device_type = "METAL"; p.get_devices()
    for d in p.devices: d.use = d.type == "METAL"
    c.device = "GPU"
bpy.ops.render.render(write_still=True); print("saved", path)

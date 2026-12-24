"""Renders the pictures of the vinyl room (Resources/Vinyl) with Blender. Everything in it is modelled here, nothing is downloaded.

usage: blender -b -P scripts/vinyl-room.py -- <outdir> <width> <samples> <what...>
what:  day0 day1 night        the room (two positions of the leaves outside the window)
       arm-day arm-night      the tonearm alone with its shadow, one picture per angle
       pile-day pile-night    the played sleeves on the desk, one picture per number of them (pile-day:3,24 for only those)
       points                 where things are in the picture (points.json)
"""
import bpy, json, math, os, random, sys
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector

out, width, samples, *what = sys.argv[sys.argv.index("--") + 1:]
W, SAMPLES = int(width), int(samples); H = W * 10 // 16
os.makedirs(out, exist_ok=True)
random.seed(4)
bpy.ops.wm.read_factory_settings(use_empty=True)
S = bpy.context.scene

# ---------- materials
def material(name, color=(1, 1, 1), rough=0.5, metal=0.0, **more):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1); b.inputs["Roughness"].default_value = rough; b.inputs["Metallic"].default_value = metal
    for k, v in more.items(): b.inputs[k.replace("_", " ")].default_value = v
    return m, m.node_tree, b

def link(t, a, ao, b, bi): t.links.new(a.outputs[ao], b.inputs[bi])

def wood(name, dark, light, scale, rough=0.42, along="X", bump=0.05):
    m, t, b = material(name, rough=rough)
    N = t.nodes.new
    co = N("ShaderNodeTexCoord"); mp = N("ShaderNodeMapping")
    s = (0.35, 5.5, 5.5) if along == "X" else (5.5, 0.35, 5.5)
    mp.inputs["Scale"].default_value = [v * scale for v in s]; link(t, co, "Object", mp, "Vector")
    big = N("ShaderNodeTexNoise"); big.inputs["Scale"].default_value = 1.6; big.inputs["Detail"].default_value = 5; big.inputs["Distortion"].default_value = 1.4; link(t, mp, "Vector", big, "Vector")
    fine = N("ShaderNodeTexNoise"); fine.inputs["Scale"].default_value = 16; fine.inputs["Detail"].default_value = 8; fine.inputs["Roughness"].default_value = 0.7; link(t, mp, "Vector", fine, "Vector")
    mix = N("ShaderNodeMix"); mix.data_type = "FLOAT"; mix.inputs[0].default_value = 0.42; link(t, big, "Fac", mix, 2); link(t, fine, "Fac", mix, 3)
    ramp = N("ShaderNodeValToRGB"); e = ramp.color_ramp.elements
    e[0].position = 0.33; e[0].color = (*dark, 1); e[1].position = 0.68; e[1].color = (*light, 1); link(t, mix, 0, ramp, "Fac")
    link(t, ramp, "Color", b, "Base Color")
    bp = N("ShaderNodeBump"); bp.inputs["Strength"].default_value = bump; bp.inputs["Distance"].default_value = 0.002; link(t, fine, "Fac", bp, "Height"); link(t, bp, "Normal", b, "Normal")
    return m

desk_m = wood("desk", (0.085, 0.032, 0.013), (0.27, 0.115, 0.045), 1.7, 0.36)
walnut = wood("walnut", (0.045, 0.02, 0.011), (0.17, 0.08, 0.038), 5, 0.4)
oak = wood("oak", (0.24, 0.13, 0.06), (0.45, 0.28, 0.14), 6, 0.5)

wall_m, t, b = material("wall", (0.60, 0.52, 0.43), 0.92)
n = t.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = 55; n.inputs["Detail"].default_value = 9
bp = t.nodes.new("ShaderNodeBump"); bp.inputs["Strength"].default_value = 0.1; bp.inputs["Distance"].default_value = 0.004; link(t, n, "Fac", bp, "Height"); link(t, bp, "Normal", b, "Normal")

paper, t, b = material("paper", (0.80, 0.80, 0.80), 0.62)  # the live cover is multiplied into this, so it stays grey-white
n = t.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = 320; n.inputs["Detail"].default_value = 6
bp = t.nodes.new("ShaderNodeBump"); bp.inputs["Strength"].default_value = 0.09; bp.inputs["Distance"].default_value = 0.0006; link(t, n, "Fac", bp, "Height"); link(t, bp, "Normal", b, "Normal")
edge = material("edge", (0.62, 0.57, 0.48), 0.8)[0]
deck_m = material("deck", (0.028, 0.030, 0.033), 0.34, 0.0, Coat_Weight=0.25, Coat_Roughness=0.2)[0]
steel = material("steel", (0.62, 0.62, 0.63), 0.24, 1.0)[0]
brass = material("brass", (0.72, 0.48, 0.20), 0.27, 1.0)[0]
black = material("black", (0.012, 0.012, 0.013), 0.42)[0]
rubber = material("rubber", (0.02, 0.02, 0.02), 0.8)[0]
amber = material("amber", (0.85, 0.24, 0.05), 0.35)[0]

vinyl, t, b = material("vinyl", (0.006, 0.006, 0.007), 0.27, 0.0, Anisotropic=0.85, Specular_IOR_Level=0.7)
N = t.nodes.new
co = N("ShaderNodeTexCoord"); ln = N("ShaderNodeVectorMath"); ln.operation = "LENGTH"; link(t, co, "Object", ln, 0)
wv = N("ShaderNodeMath"); wv.operation = "MULTIPLY"; wv.inputs[1].default_value = 5200; link(t, ln, "Value", wv, 0)
sn = N("ShaderNodeMath"); sn.operation = "SINE"; link(t, wv, 0, sn, 0)
gaps = N("ShaderNodeValToRGB"); gaps.color_ramp.interpolation = "LINEAR"  # the smooth rings between songs
c = gaps.color_ramp; c.elements[0].position = 0; c.elements[0].color = (1, 1, 1, 1); c.elements[1].position = 1; c.elements[1].color = (1, 1, 1, 1)
for r in (0.0752, 0.0925, 0.1090, 0.1262):
    for d, v in ((-0.0009, 1), (0, 0.0), (0.0009, 1)): e = c.elements.new((r + d) / 0.16); e.color = (v, v, v, 1)
sc = N("ShaderNodeMath"); sc.operation = "DIVIDE"; sc.inputs[1].default_value = 0.16; link(t, ln, "Value", sc, 0); link(t, sc, 0, gaps, "Fac")
hh = N("ShaderNodeMath"); hh.operation = "MULTIPLY"; link(t, sn, 0, hh, 0); link(t, gaps, "Color", hh, 1)
bp = N("ShaderNodeBump"); bp.inputs["Strength"].default_value = 0.16; bp.inputs["Distance"].default_value = 0.0004; link(t, hh, 0, bp, "Height"); link(t, bp, "Normal", b, "Normal")
tg = N("ShaderNodeTangent"); tg.direction_type = "RADIAL"; tg.axis = "Z"; link(t, tg, "Tangent", b, "Tangent")
rg = N("ShaderNodeMapRange"); rg.inputs["To Min"].default_value = 0.1; rg.inputs["To Max"].default_value = 0.29; link(t, gaps, "Color", rg, "Value"); link(t, rg, "Result", b, "Roughness")

# ---------- shapes
def add(o, m=None, parent=None, smooth=False):
    if m: o.data.materials.append(m)
    if parent: o.parent = parent
    if smooth:
        for p in o.data.polygons: p.use_smooth = True
    return o
def box(name, size, at, m, bevel=0.002, parent=None, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=at, rotation=rot); o = bpy.context.object; o.name = name; o.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel: v = o.modifiers.new("b", "BEVEL"); v.width = bevel; v.segments = 4; v.limit_method = "ANGLE"
    return add(o, m, parent, True)
def cyl(name, r, h, at, m, parent=None, rot=(0, 0, 0), bevel=0.0008, n=128):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=h, location=at, rotation=rot, vertices=n); o = bpy.context.object; o.name = name
    if bevel: v = o.modifiers.new("b", "BEVEL"); v.width = bevel; v.segments = 3; v.limit_method = "ANGLE"
    return add(o, m, parent, True)
def spun(name, corners, at, m, n=160):  # a profile (r, z) turned around, its corners rounded off
    profile = []
    for i in range(len(corners) - 1):
        a, b, c, d = corners[max(0, i - 1)], corners[i], corners[i + 1], corners[min(len(corners) - 1, i + 2)]
        for k in range(8):
            u = k / 8; profile.append(tuple(max(0, 0.5 * (2 * b[j] + (c[j] - a[j]) * u + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * u * u + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * u ** 3)) for j in (0, 1)))
    profile.append(corners[-1])
    vs, fs = [], []
    for i in range(n):
        a = 2 * math.pi * i / n
        vs += [(r * math.cos(a), r * math.sin(a), z) for r, z in profile]
    k = len(profile)
    for i in range(n):
        for j in range(k - 1): fs.append((i * k + j, ((i + 1) % n) * k + j, ((i + 1) % n) * k + j + 1, i * k + j + 1))
    me = bpy.data.meshes.new(name); me.from_pydata(vs, [], fs); me.update(); o = bpy.data.objects.new(name, me); S.collection.objects.link(o); o.location = at
    return add(o, m, None, True)
def tube(name, pts, r, m, parent=None):
    cu = bpy.data.curves.new(name, "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = r; cu.bevel_resolution = 8; cu.resolution_u = 24
    sp = cu.splines.new("BEZIER"); sp.bezier_points.add(len(pts) - 1)
    for q, p in zip(sp.bezier_points, pts): q.co = p; q.handle_left_type = q.handle_right_type = "AUTO"
    o = bpy.data.objects.new(name, cu); S.collection.objects.link(o); cu.materials.append(m); o.parent = parent
    return o

box("desk", (4.4, 1.25, 0.05), (0, 0.02, -0.025), desk_m, 0.004)
box("wall", (6, 0.05, 3.2), (0, 0.67, 1.2), wall_m, 0)

# the deck
TT = Vector((0.0, 0.06, 0))
for dx in (-0.19, 0.19):
    for dy in (-0.14, 0.14): cyl("foot", 0.018, 0.016, TT + Vector((dx, dy, 0.008)), rubber)
box("plinth", (0.47, 0.37, 0.052), TT + Vector((0, 0, 0.042)), walnut, 0.005)
box("top", (0.455, 0.355, 0.006), TT + Vector((0, 0, 0.071)), deck_m, 0.002)
PC = TT + Vector((-0.055, 0.0, 0))  # middle of the platter
cyl("platter", 0.1535, 0.02, PC + Vector((0, 0, 0.0875)), steel, bevel=0.003, n=256)
cyl("mat", 0.150, 0.003, PC + Vector((0, 0, 0.0985)), rubber, n=256)
TOP = 0.1022
cyl("record", 0.150, 0.0022, PC + Vector((0, 0, TOP - 0.0011)), vinyl, bevel=0.0006, n=256)
label = cyl("label", 0.050, 0.0004, PC + Vector((0, 0, TOP + 0.0002)), paper, bevel=0, n=128)
cyl("spindle", 0.0034, 0.012, PC + Vector((0, 0, TOP + 0.005)), steel, bevel=0.0012, n=48)
cyl("knob", 0.016, 0.014, TT + Vector((0.185, -0.135, 0.081)), brass, bevel=0.002)
cyl("dot", 0.0035, 0.002, TT + Vector((0.145, -0.145, 0.0745)), amber)

# the arm, turning around its own upright
PV = TT + Vector((0.168, 0.105, 0))
cyl("armbase", 0.030, 0.012, PV + Vector((0, 0, 0.080)), steel, bevel=0.003); cyl("armpost", 0.017, 0.040, PV + Vector((0, 0, 0.100)), black, bevel=0.002)
ARMZ = 0.128
arm = bpy.data.objects.new("arm", None); S.collection.objects.link(arm); arm.location = PV + Vector((0, 0, ARMZ))
LEN = 0.226  # upright to needle
cyl("yoke", 0.0125, 0.024, (0, 0, 0), steel, arm, bevel=0.003)
tube("wand", [(0, 0.004, 0), (0, -0.07, 0.002), (0.0, -0.15, -0.003), (0.0, -LEN + 0.014, -0.0125)], 0.0042, steel, arm)
tube("tail", [(0, 0, 0), (0, 0.055, 0.001)], 0.0052, steel, arm)
cyl("weight", 0.0175, 0.030, (0, 0.052, 0.001), black, arm, (math.pi / 2, 0, 0), 0.003); cyl("weightring", 0.0179, 0.004, (0, 0.040, 0.001), brass, arm, (math.pi / 2, 0, 0), 0.0006)
hs = box("shell", (0.017, 0.040, 0.0055), (0.0, -LEN + 0.013, -0.0135), black, 0.0018, arm, (0.07, 0, math.radians(-20)))
box("cartridge", (0.014, 0.018, 0.0105), (-0.002, -LEN + 0.006, -0.0195), amber, 0.0012, arm, (0.05, 0, math.radians(-20)))
arm_parts = [o for o in S.objects if o.parent == arm]
d = PC - PV; D = math.hypot(d.x, d.y); toward = math.atan2(d.y, d.x)
def angle(r):  # turn that puts the needle r away from the middle of the record
    return toward + math.acos((LEN ** 2 + D ** 2 - r ** 2) / (2 * LEN * D)) - (-math.pi / 2)
REST, START, END = math.radians(4), angle(0.146), angle(0.060)
if START > 0: START -= 2 * math.pi
if END > 0: END -= 2 * math.pi
ANGLES = [REST] + [START + (END - START) * i / 7 for i in range(8)]
arm.rotation_euler.z = REST

# the cover on its ledge
SL = 0.315
ledge = box("ledge", (0.36, 0.075, 0.020), (-0.475, 0.225, 0.010), oak, 0.003, None, (0, 0, math.radians(7))); lip = box("lip", (0.36, 0.010, 0.014), (-0.4705, 0.1905, 0.0265), oak, 0.002, None, (0, 0, math.radians(7)))
stand = bpy.data.objects.new("stand", None); S.collection.objects.link(stand)
stand.matrix_world = Matrix.Translation((-0.4725, 0.207, 0.020)) @ Matrix.Rotation(math.radians(7), 4, "Z") @ Matrix.Rotation(math.radians(-11), 4, "X")
def sleeve(name, parent=None, th=0.0042):  # upright: x to the right, z up, its face at y = 0
    me = bpy.data.meshes.new(name); h = SL / 2
    me.from_pydata([(-h, 0, 0), (h, 0, 0), (h, 0, SL), (-h, 0, SL), (-h, th, 0), (h, th, 0), (h, th, SL), (-h, th, SL)], [], [(0, 1, 2, 3), (5, 4, 7, 6), (1, 5, 6, 2), (4, 0, 3, 7), (3, 2, 6, 7), (4, 5, 1, 0)])
    o = bpy.data.objects.new(name, me); S.collection.objects.link(o); me.materials.append(paper); me.materials.append(edge)
    for i, p in enumerate(me.polygons): p.material_index = 0 if i == 0 else 1
    o.parent = parent
    return o
cover = sleeve("cover", stand)

# the pile of played sleeves, laid down by hand: never quite straight
PILE, TH = 24, 0.0030
hand = random.Random(11); stack = []
for i in range(PILE):
    x, y, a = 0.505 + hand.uniform(-0.011, 0.011), 0.022 + hand.uniform(-0.011, 0.011), hand.uniform(2.5, 8.5) * (-1 if i % 2 == 0 else 1)
    o = sleeve(f"s{i}", th=TH); o.matrix_world = Matrix.Translation((x, y - SL / 2, TH + 0.0002 + i * (TH + 0.0003))) @ Matrix.Rotation(math.radians(a), 4, "Z") @ Matrix.Rotation(math.radians(-90), 4, "X"); stack.append(o)

# a mushroom lamp
LP = Vector((0.66, 0.40, 0))
opal, t, b = material("opal", (0.93, 0.83, 0.66), 0.25, 0.0, Transmission_Weight=0.35, Coat_Weight=0.4)
spun("lampfoot", [(0, 0), (0.070, 0), (0.074, 0.006), (0.068, 0.014), (0.030, 0.026), (0.016, 0.06), (0.013, 0.13), (0.016, 0.205), (0.024, 0.215), (0, 0.216)], LP, brass)
shade = spun("shade", [(0.128, 0.205), (0.133, 0.212), (0.131, 0.235), (0.118, 0.275), (0.092, 0.308), (0.055, 0.328), (0.018, 0.336), (0, 0.337)], LP, opal)
sol = shade.modifiers.new("s", "SOLIDIFY"); sol.thickness = 0.004
bulb = cyl("bulb", 0.020, 0.05, LP + Vector((0, 0, 0.245)), material("bulb", (1, 1, 1))[0], bevel=0.01)

# a framed print, made of a few shapes
F = Vector((0.13, 0.630, 0.735)); FW, FH = 0.50, 0.42
for w, h, x, z in ((FW + 0.05, 0.025, 0, FH / 2 + 0.0125), (FW + 0.05, 0.025, 0, -FH / 2 - 0.0125), (0.025, FH, FW / 2 + 0.0125, 0), (0.025, FH, -FW / 2 - 0.0125, 0)): box("frame", (w, 0.026, h), F + Vector((x, 0, z)), walnut, 0.002)
box("mount", (FW, 0.006, FH), F + Vector((0, 0.006, 0)), material("mount", (0.80, 0.76, 0.68), 0.9)[0], 0)
box("print", (FW - 0.13, 0.003, FH - 0.12), F + Vector((0, 0.0025, 0)), material("print", (0.20, 0.29, 0.29), 0.9)[0], 0)
for i, (x, z, r, c) in enumerate(((-0.06, 0.04, 0.062, (0.78, 0.33, 0.13)), (0.07, -0.05, 0.085, (0.72, 0.55, 0.30)), (0.02, -0.115, 0.05, (0.10, 0.15, 0.17)))):
    cyl("sun", r, 0.001, F + Vector((x, 0.0005 - i * 0.0004, z if r < 0.08 else z)), material(f"sun{i}", c, 0.9)[0], rot=(math.pi / 2, 0, 0), bevel=0)

# a small plant in the corner
pot = spun("pot", [(0, 0), (0.045, 0), (0.058, 0.085), (0.060, 0.09), (0.054, 0.09), (0.05, 0.075), (0, 0.072)], Vector((-0.79, 0.36, 0)), material("clay", (0.52, 0.42, 0.33), 0.85)[0])
leaf_m, t, b = material("leaf", (0.055, 0.12, 0.045), 0.42, 0.0, Subsurface_Weight=0.1)
def leaf(name, at, turn, lean, size, m=leaf_m):
    vs, fs = [], []; n = 14
    for i in range(n + 1):
        u = i / n; w = 0.23 * math.sin(math.pi * u ** 0.75) * size + 0.0006; y = u * size; z = -0.35 * size * u * u
        vs += [(-w, y, z + w * 0.35), (0, y, z), (w, y, z + w * 0.35)]
    for i in range(n): k = i * 3; fs += [(k, k + 1, k + 4, k + 3), (k + 1, k + 2, k + 5, k + 4)]
    me = bpy.data.meshes.new(name); me.from_pydata(vs, [], fs); me.update(); o = bpy.data.objects.new(name, me); S.collection.objects.link(o)
    o.matrix_world = Matrix.Translation(at) @ Matrix.Rotation(turn, 4, "Z") @ Matrix.Rotation(lean, 4, "X")
    return add(o, m, None, True)
for i in range(17):
    a = i * 2.4; h = 0.09 + 0.014 * i
    p = Vector((-0.79 + 0.012 * math.cos(a), 0.36 + 0.012 * math.sin(a), h)); tube("stem", [(-0.79, 0.36, 0.07), (-0.79 + 0.006 * math.cos(a), 0.36 + 0.006 * math.sin(a), h * 0.7), p], 0.0016, leaf_m); leaf("leaf", p, a - math.pi / 2, math.radians(48 - i * 2.4), 0.115 + 0.03 * random.random())

# ---------- light
world = bpy.data.worlds.new("w"); S.world = world; world.use_nodes = True; sky = world.node_tree.nodes["Background"]
def sun(name, power, color, toward_pt, frm, size):
    l = bpy.data.lights.new(name, "SUN"); l.energy = power; l.color = color; l.angle = size; o = bpy.data.objects.new(name, l); S.collection.objects.link(o)
    o.rotation_euler = (Vector(toward_pt) - Vector(frm)).to_track_quat("-Z", "Y").to_euler(); return o
def area(name, power, color, at, to, size):
    l = bpy.data.lights.new(name, "AREA"); l.energy = power; l.color = color; l.size = size; o = bpy.data.objects.new(name, l); S.collection.objects.link(o)
    o.location = at; o.rotation_euler = (Vector(to) - Vector(at)).to_track_quat("-Z", "Y").to_euler(); return o
SUNFROM = Vector((-3.0, -2.2, 2.55)); SUNTO = Vector((0.0, 0.5, 0.30))
day_l = [sun("sun", 9.0, (1, 0.79, 0.54), SUNTO, SUNFROM, math.radians(0.9)), area("fill", 34, (0.86, 0.91, 1), (-2.2, -2.2, 2.4), (0, 0.2, 0.2), 2.6), area("sheen", 5, (1, 0.93, 0.84), (-0.5, 1.6, 2.2), (0, 0.06, 0.1), 0.5)]
night_l = [area("lampdown", 5.5, (1, 0.56, 0.22), LP + Vector((0, 0, 0.225)), LP, 0.13), area("rim", 1.6, (0.42, 0.52, 1), (-2.6, -0.8, 1.7), (-0.4, 0.2, 0.1), 1.2), area("soft", 15, (1, 0.60, 0.33), (0.5, -2.0, 2.1), (-0.1, 0.2, 0), 1.6),
           area("other lamp", 7.5, (1, 0.54, 0.25), (-1.25, 0.15, 0.75), (-0.75, 0.66, 0.42), 0.18), area("sheen", 2.6, (1, 0.66, 0.38), (0.5, 1.6, 1.9), (0, 0.06, 0.1), 0.4)]
night_l[0].visible_glossy = night_l[3].visible_glossy = False
pt = bpy.data.lights.new("glow", "POINT"); pt.energy = 11; pt.color = (1, 0.58, 0.25); pt.shadow_soft_size = 0.03; po = bpy.data.objects.new("glow", pt); S.collection.objects.link(po); po.location = LP + Vector((0, 0, 0.262)); night_l.append(po)

# the window the sun comes through, and a tree outside it: only their shadows are seen
dirn = (SUNTO - SUNFROM).normalized(); q = dirn.to_track_quat("-Z", "Y"); mid = SUNTO - dirn * 2.3
gobo = bpy.data.objects.new("gobo", None); S.collection.objects.link(gobo); gobo.matrix_world = Matrix.Translation(mid) @ q.to_matrix().to_4x4()
dark = material("dark", (0, 0, 0), 1)[0]
def pane(w, h, x, y): o = box("pane", (w, h, 0.02), (x, y, 0), dark, 0, gobo); return o
panes = [pane(4, 1.6, 0, 1.42), pane(4, 1.6, 0, -1.52), pane(1.6, 4, -1.60, 0), pane(1.6, 4, 1.62, 0), pane(0.035, 4, 0.02, 0), pane(4, 0.030, 0, 0.24), pane(4, 0.030, 0, -0.16)]
tree = bpy.data.objects.new("tree", None); S.collection.objects.link(tree); tree.parent = gobo
twigs = []
for b_ in range(5):
    x0 = -0.98 + b_ * 0.11; y0 = -0.38 + b_ * 0.07
    pts = [(x0 + 0.22 * u + 0.05 * math.sin(u * 5 + b_), y0 + 0.75 * u + 0.1 * math.sin(u * 3 + b_), -0.5) for u in (0, 0.3, 0.6, 1)]
    tw = tube("twig", pts, 0.004, dark, tree); twigs.append(tw)
    for i in range(13):
        u = 0.12 + 0.88 * i / 12; x = x0 + 0.22 * u + 0.05 * math.sin(u * 5 + b_); y = y0 + 0.75 * u + 0.1 * math.sin(u * 3 + b_)
        l = leaf("outleaf", Vector((0, 0, 0)), 0, 0, 0.15 + 0.06 * random.random(), dark); l.parent = tree; l.matrix_local = Matrix.Translation((x, y, -0.5)) @ Matrix.Rotation(random.uniform(-2.4, 0.9), 4, "Z") @ Matrix.Rotation(random.uniform(-0.5, 0.5), 4, "Y"); twigs.append(l)
hidden_from_camera = panes + twigs
for o in hidden_from_camera:
    o.visible_camera = o.visible_diffuse = o.visible_glossy = o.visible_transmission = False

# ---------- camera
cam = bpy.data.cameras.new("cam"); cam.lens = 60; cam.sensor_width = 36; co_ = bpy.data.objects.new("cam", cam); S.collection.objects.link(co_); S.camera = co_
co_.location = (0.02, -2.30, 0.98); co_.rotation_euler = (Vector((0.02, 0.25, 0.232)) - co_.location).to_track_quat("-Z", "Y").to_euler()

S.render.engine = "CYCLES"; S.cycles.samples = SAMPLES; S.cycles.use_denoising = True; S.cycles.denoiser = "OPENIMAGEDENOISE"; S.cycles.use_adaptive_sampling = True; S.cycles.adaptive_threshold = 0.012
S.cycles.max_bounces = 7; S.cycles.sample_clamp_indirect = 6; S.cycles.caustics_reflective = S.cycles.caustics_refractive = False
pr = bpy.context.preferences.addons["cycles"].preferences; pr.compute_device_type = "METAL"; pr.get_devices()
for dv in pr.devices: dv.use = dv.type == "METAL"
S.cycles.device = "GPU"; S.render.use_persistent_data = True
S.render.resolution_x, S.render.resolution_y, S.render.resolution_percentage = W, H, 100
S.view_settings.view_transform = "AgX"; S.view_settings.look = "AgX - Medium High Contrast"

def mood(day):
    for o in day_l: o.hide_render = not day
    for o in night_l: o.hide_render = day
    for o in hidden_from_camera: o.hide_render = not day
    sky.inputs["Color"].default_value = (0.78, 0.86, 1, 1) if day else (0.30, 0.36, 0.6, 1); sky.inputs["Strength"].default_value = 0.42 if day else 0.018
    b = bulb.active_material.node_tree.nodes["Principled BSDF"]; b.inputs["Emission Color"].default_value = (1, 0.62, 0.28, 1); b.inputs["Emission Strength"].default_value = 0 if day else 60
    o = opal.node_tree.nodes["Principled BSDF"]; o.inputs["Emission Color"].default_value = (1, 0.52, 0.19, 1); o.inputs["Emission Strength"].default_value = 0 if day else 1.5
    S.view_settings.exposure = 0.38 if day else 0.62
def wind(k):  # three moments of a light breeze
    tree.rotation_euler.z = (0, 0.022, -0.016)[k]; tree.location = ((0, 0, 0), (0.014, 0.010, 0), (-0.012, 0.008, 0))[k]
def show(only=None):
    for o in S.objects:
        if o.type in ("MESH", "CURVE"): o.is_shadow_catcher = False; o.is_holdout = False
    for o in arm_parts: o.hide_render = only != "arm"
    for i, o in enumerate(stack): o.hide_render = True
def render(name, alpha=False):
    S.render.film_transparent = alpha; f = S.render.image_settings; f.file_format = "PNG"; f.color_mode = "RGBA" if alpha else "RGB"; f.color_depth = "8"
    S.render.filepath = os.path.join(out, name + ".png"); bpy.ops.render.render(write_still=True); print("RENDERED", name, flush=True)
def region(pts, pad):
    xs, ys = zip(*pts); S.render.use_border = S.render.use_crop_to_border = True
    S.render.border_min_x, S.render.border_max_x, S.render.border_min_y, S.render.border_max_y = max(0, min(xs) - pad), min(1, max(xs) + pad), max(0, min(ys) - pad), min(1, max(ys) + pad)
def seen(p): v = world_to_camera_view(S, co_, Vector(p)); return (v.x, v.y)  # 0 to 1, y up

bpy.context.view_layer.update()
def face(o): return [seen(o.matrix_world @ Vector(p)) for p in ((-SL / 2, 0, SL), (SL / 2, 0, SL), (SL / 2, 0, 0), (-SL / 2, 0, 0))]  # top left, top right, bottom right, bottom left
def around(c, r, z): return [seen((c.x + r * math.cos(a), c.y + r * math.sin(a), z)) for a in (0, math.pi / 2, math.pi, -math.pi / 2)]
needles = []; LOW = 0.108
for a in ANGLES: needles.append(seen((PV.x + LEN * math.sin(a), PV.y - LEN * math.cos(a), TOP)))
points = {"cover": face(cover), "lip": [seen(lip.matrix_world @ Vector(c)) for c in lip.bound_box],  # stands in front of the cover's foot
           "pile": [face(o) for o in stack], "pileUnder": [[seen(o.matrix_world @ Vector(p)) for p in ((-SL / 2, TH, SL), (SL / 2, TH, SL), (SL / 2, TH, 0), (-SL / 2, TH, 0))] for o in stack], "label": around(PC, 0.050, TOP), "record": around(PC, 0.150, TOP), "middle": seen((PC.x, PC.y, TOP)),
          "pivot": seen((PV.x, PV.y, LOW)), "pivotX": seen((PV.x + 0.1, PV.y, LOW)), "pivotY": seen((PV.x, PV.y + 0.1, LOW)),  # at the height of the head, the part people watch
          "angles": ANGLES, "needles": needles, "lamp": [seen(LP + Vector((x, 0, z))) for x, z in ((-0.14, 0), (0.14, 0.34))],
          "deskEdge": seen((0, 0.645, 0))[1], "frame": [seen(F + Vector((-FW / 2 - 0.03, 0, -FH / 2 - 0.03))), seen(F + Vector((FW / 2 + 0.03, 0, FH / 2 + 0.03)))]}

for w in what:
    if w.startswith("day") or w == "night":
        mood(w != "night"); wind(int(w[3]) if w[:3] == "day" and w[3:] else 0); show(); render(w)
    elif w.startswith("arm-") or w.startswith("pile-"):
        w, _, some = w.partition(":"); kind, m = w.split("-"); mood(m == "day"); wind(0); show(kind)
        for o in hidden_from_camera: o.hide_render = True  # or the window's shadow would be in here a second time
        for o in S.objects:  # everything else only catches the shadow
            if o.type in ("MESH", "CURVE") and o not in arm_parts and o not in stack and o not in hidden_from_camera: o.is_shadow_catcher = True
        if kind == "arm":
            region(needles + [seen((PV.x + 0.10, PV.y + 0.09, ARMZ)), seen((PV.x + 0.10, PV.y - LEN, TOP)), points["pivot"]], 0.045)
            points["armBox"] = [S.render.border_min_x, S.render.border_min_y, S.render.border_max_x, S.render.border_max_y]
            for i, a in enumerate(ANGLES): arm.rotation_euler.z = a; render(f"arm-{m}-{i}", True)
            arm.rotation_euler.z = REST
        else:
            every = [p for f in points["pile"] + points["pileUnder"] for p in f]
            region(every + [(1, 0), (min(p[0] for p in every), 0)], 0.06); points["pileBox"] = [S.render.border_min_x, S.render.border_min_y, S.render.border_max_x, S.render.border_max_y]
            for n in ([int(k) for k in some.split(",")] if some else range(1, PILE + 1)):  # the whole pile each time: shadows of single sleeves laid over each other would add up to black
                for j, u in enumerate(stack): u.hide_render = j >= n
                render(f"pile-{m}-{n}", True)
        S.render.use_border = S.render.use_crop_to_border = False
if "points" in what or any("-" in w for w in what):
    old = os.path.join(out, "points.json"); had = json.load(open(old)) if os.path.exists(old) else {}
    had.update(points); json.dump(had, open(old, "w"), indent=1)

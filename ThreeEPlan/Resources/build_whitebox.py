"""
Rebuild the whitebox in Blender from scene.json (with real door and window openings), at real size, in metres, Z up.

Usage:
  1. From the command line (no UI):
     blender --background --python build_whitebox.py -- /path/to/scene.json [/path/to/output.blend]
  2. In Blender: open this file in the Scripting workspace and click “Run Script”. It reads scene.json from this script's folder;
     if it can't be found, set SCENE_JSON below to the full path of scene.json.

Collections created:
  Walls            walls (door and window openings already cut out)
  Floors           one floor per room
  Ceilings         ceilings (hidden by default)
  Openings_Ref     wireframe reference boxes for doors and windows (not rendered); custom properties hold type and size
  Columns          manually tagged columns become boxes; detected pilasters are already part of the walls, so only a marker with size properties is added
  Stairs           every step of the staircases
  Annotations      user notes and measurements (Empty objects; custom properties hold text and photo paths)
  Photo_Cameras    one camera per site photo (same position, direction and field of view as the photo; the photo is the camera background).
                   Switch the viewport to a camera (numpad 0) to overlay the whitebox on the real photo
"""

import json
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

SCENE_JSON = ""  # set the full path of scene.json here if needed


def resolve_paths():
    argv = sys.argv
    if "--" in argv:
        args = argv[argv.index("--") + 1:]
        if args:
            return args[0], (args[1] if len(args) > 1 else None)
    if SCENE_JSON:
        return SCENE_JSON, None
    candidates = []
    try:
        candidates.append(os.path.dirname(os.path.abspath(__file__)))
    except NameError:
        pass
    if bpy.data.filepath:
        candidates.append(os.path.dirname(bpy.data.filepath))
    for d in candidates:
        p = os.path.join(d, "scene.json")
        if os.path.exists(p):
            return p, None
    raise FileNotFoundError("scene.json not found; set SCENE_JSON at the top of the script")


def get_collection(name, hide_viewport=False, hide_render=False):
    col = bpy.data.collections.get(name)
    if col is None:
        col = bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(col)
    col.hide_viewport = hide_viewport
    col.hide_render = hide_render
    return col


def get_material(name, rgba):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    mat.diffuse_color = rgba
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = rgba
        bsdf.inputs["Roughness"].default_value = 0.85
    return mat


def make_box(name, center, size, yaw, col, mat):
    cx, cy, cz = center
    sx, sy, sz = size
    c, s = math.cos(yaw), math.sin(yaw)
    verts = []
    for dz in (-0.5, 0.5):
        for dx, dy in ((-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)):
            lx, ly = dx * sx, dy * sy
            verts.append((cx + lx * c - ly * s, cy + lx * s + ly * c, cz + dz * sz))
    faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mat)
    col.objects.link(obj)
    return obj


def make_slab(name, polygon, z, col, mat, facing_up=True):
    verts = [(p["x"], p["y"], z) for p in polygon]
    face = list(range(len(verts)))
    if not facing_up:
        face.reverse()
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], [face])
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mat)
    col.objects.link(obj)
    return obj


def wall_pieces(length, height, openings):
    """Same algorithm as WhiteboxBuilder.pieces in the app: split a wall into solid blocks around its openings"""
    eps = 0.005
    spans = []
    for o in openings:
        a = max(0.0, o["centerOffset"] - o["width"] / 2)
        b = min(length, o["centerOffset"] + o["width"] / 2)
        z0 = max(0.0, o["sillHeight"])
        z1 = min(height, o["sillHeight"] + o["height"])
        if b - a > 0.01 and z1 - z0 > 0.01:
            spans.append((a, b, z0, z1, o.get("below", "wall") == "wall", o.get("above", "wall") == "wall"))
    spans.sort()
    pieces = []
    cursor = 0.0
    for a, b, z0, z1, below, above in spans:
        a = max(a, cursor)
        if a > cursor + eps:
            pieces.append((cursor, a, 0.0, height))
        if b > a + eps:
            if below and z0 > eps:
                pieces.append((a, b, 0.0, z0))
            if above and z1 < height - eps:
                pieces.append((a, b, z1, height))
        cursor = max(cursor, b)
    if cursor < length - eps:
        pieces.append((cursor, length, 0.0, height))
    return pieces


def stair_steps(st):
    """Same algorithm as Stair.layout in the app: (corner points, top level, is landing) of every step, from the bottom up.
    A corner of winding steps is one block."""
    yaw, w, t = st["yaw"], st["width"], st["tread"]
    shape = st.get("shape", "straight")
    turns = {"straight": 0, "lShape": 1, "uShape": 1, "threeFlights": 2}.get(shape, 0)
    winders = st.get("winders") or 0
    corner = min(winders, 4) if shape in ("lShape", "threeFlights") and winders >= 2 else 1
    n = min(max(st["steps"], 2 if turns == 0 else turns + 1 + turns * corner), 200)
    riser, base = st["rise"] / n, st.get("base", 0.0)
    side = 1.0 if st.get("turnsRight", True) else -1.0
    depth, gap = max(st.get("landing") or w, 0.01), st.get("gap")

    free = n - turns * corner
    if turns == 0:
        flights = [n]
    elif turns == 1:
        first = min(max(st.get("firstSteps") or free // 2, 1), free - 1)
        flights = [first, free - first]
    else:
        middle = min(max(st.get("middleSteps") or free // 4, 1), free - 2)
        rest = free - middle
        first = min(max(st.get("firstSteps") or (rest + 1) // 2, 1), rest - 1)
        flights = [first, middle, rest - first]
    middle_tread = t
    if turns == 2 and gap is not None and gap > t * flights[1] * 0.5:
        middle_tread = gap / flights[1]

    x, y = st["start"]["x"], st["start"]["y"]
    dx, dy = math.cos(yaw), math.sin(yaw)
    across, k, out = w, 0, []

    def block(u0, u1, v0, v1):
        # u to the right hand, v ahead of the point reached
        pts = [(x + dy * u + dx * v, y - dx * u + dy * v) for u, v in ((u0, v0), (u1, v0), (u1, v1), (u0, v1))]
        area = sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(pts, pts[1:] + pts[:1]))
        return pts if area > 0 else pts[::-1]

    for i, count in enumerate(flights):
        deep = middle_tread if i == 1 else t
        for j in range(count):
            k += 1
            out.append((block(-across / 2, across / 2, j * deep, (j + 1) * deep), base + riser * k, False))
        x, y = x + dx * deep * count, y + dy * deep * count
        if i + 1 == len(flights):
            break
        if shape == "uShape":
            reach = side * (across + max(gap or 0.0, 0.0))
            k += 1
            out.append((block(-side * across / 2, reach + side * across / 2, 0.0, depth), base + riser * k, True))
            x, y = x + dy * reach, y - dx * reach
            dx, dy = -dx, -dy
        else:
            ahead = depth if i == 0 else w
            out.append((block(-across / 2, across / 2, 0.0, ahead), base + riser * (k + 1), corner == 1))
            k += corner
            x, y = x + dx * ahead / 2 + dy * side * across / 2, y + dy * ahead / 2 - dx * side * across / 2
            dx, dy = dy * side, -dx * side
            across = ahead
    return out, riser, base


def end_extensions(wall, walls):
    """Same as WhiteboxBuilder.endExtensions in the app: at outside corners, extend the wall by the other wall's thickness to fill the missing corner"""
    def ext(px, py):
        best = 0.0
        for other in walls:
            if other["id"] == wall["id"] or other["length"] <= 0.001:
                continue
            osx, osy = other["start"]["x"], other["start"]["y"]
            oex, oey = other["end"]["x"], other["end"]["y"]
            odx, ody = (oex - osx) / other["length"], (oey - osy) / other["length"]
            if math.hypot(osx - px, osy - py) < 0.2:
                ax, ay = odx, ody
            elif math.hypot(oex - px, oey - py) < 0.2:
                ax, ay = -odx, -ody
            else:
                continue
            if ax * wall["outward"]["x"] + ay * wall["outward"]["y"] < -0.5:
                best = max(best, other["thickness"])
        return best

    return ext(wall["start"]["x"], wall["start"]["y"]), ext(wall["end"]["x"], wall["end"]["y"])


def build_photo_cameras(data, base_dir):
    """Recreate one camera per site photo with the same position, direction and field of view, and set the photo as the camera background (look through the camera in the viewport to compare)"""
    photos = data.get("sitePhotos", [])
    if not photos:
        return
    col = get_collection("Photo_Cameras", hide_render=True)
    for ph in photos:
        cam_data = bpy.data.cameras.new(f"Cam_{ph['id']}")
        cam_data.sensor_fit = "VERTICAL"
        cam_data.angle = math.radians(ph["verticalFov"])
        cam_data.clip_start = 0.05
        cam = bpy.data.objects.new(f"Photo_{ph['id']}", cam_data)

        # A Blender camera looks along local -Z; local +Y is up in the frame
        f = Vector((ph["cameraDirection"]["x"], ph["cameraDirection"]["y"], ph["cameraDirection"]["z"])).normalized()
        u = Vector((ph["cameraUp"]["x"], ph["cameraUp"]["y"], ph["cameraUp"]["z"]))
        u = (u - f * u.dot(f)).normalized()
        z_axis = -f
        x_axis = u.cross(z_axis)
        rot = Matrix((x_axis, u, z_axis)).transposed()
        cam.matrix_world = Matrix.Translation(Vector((ph["cameraPosition"]["x"], ph["cameraPosition"]["y"],
                                                      ph["cameraPosition"]["z"]))) @ rot.to_4x4()

        cam["photo"] = ph["path"]
        cam["room"] = ph.get("roomId") or ""
        cam["wall"] = ph.get("wallId") or ""
        cam["auto"] = bool(ph.get("isAuto"))

        img_path = os.path.join(base_dir, ph["path"])
        if os.path.exists(img_path):
            bg = cam_data.background_images.new()
            bg.image = bpy.data.images.load(img_path, check_existing=True)
            bg.alpha = 0.6
            cam_data.show_background_images = True
        col.objects.link(cam)


def build(scene_path):
    with open(scene_path, "r", encoding="utf-8") as f:
        data = json.load(f)

    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.length_unit = "METERS"

    walls_col = get_collection("Walls")
    floors_col = get_collection("Floors")
    ceilings_col = get_collection("Ceilings", hide_viewport=True, hide_render=True)
    openings_col = get_collection("Openings_Ref", hide_render=True)
    columns_col = get_collection("Columns")
    stairs_col = get_collection("Stairs")
    notes_col = get_collection("Annotations", hide_render=True)

    wall_mat = get_material("Whitebox_Wall", (0.95, 0.95, 0.95, 1))
    floor_mat = get_material("Whitebox_Floor", (0.8, 0.8, 0.8, 1))
    ceiling_mat = get_material("Whitebox_Ceiling", (0.98, 0.98, 0.98, 1))
    ref_mat = get_material("Reference", (0.4, 0.7, 0.75, 1))

    rooms = {r["id"]: r for r in data["rooms"]}

    for room in data["rooms"]:
        if len(room["floorPolygon"]) < 3:
            continue
        floor = make_slab(f"Floor_{room['id']}_{room['name']}", room["floorPolygon"], 0.0, floors_col, floor_mat)
        floor["room_name"] = room["name"]
        floor["area_m2"] = round(room["area"], 2)
        make_slab(f"Ceiling_{room['id']}_{room['name']}", room["floorPolygon"], room["height"],
                  ceilings_col, ceiling_mat, facing_up=False)

    for wall in data["walls"]:
        sx, sy = wall["start"]["x"], wall["start"]["y"]
        ex, ey = wall["end"]["x"], wall["end"]["y"]
        length = wall["length"]
        if length <= 0.001:
            continue
        dx, dy = (ex - sx) / length, (ey - sy) / length
        yaw = math.atan2(dy, dx)
        t = wall["thickness"]
        ox, oy = wall["outward"]["x"] * t / 2, wall["outward"]["y"] * t / 2
        wall_openings = [o for o in data["openings"] if o["wallId"] == wall["id"]]
        room_names = ",".join(rooms[r]["name"] for r in wall["roomIds"] if r in rooms)

        ext_start, ext_end = end_extensions(wall, data["walls"])
        for i, (u0, u1, z0, z1) in enumerate(wall_pieces(length, wall["height"], wall_openings)):
            if u0 <= 0.001:
                u0 = -ext_start
            if u1 >= length - 0.001:
                u1 = length + ext_end
            u = (u0 + u1) / 2
            obj = make_box(f"Wall_{wall['id']}_{i + 1}",
                           (sx + dx * u + ox, sy + dy * u + oy, (z0 + z1) / 2),
                           (u1 - u0, t, z1 - z0), yaw, walls_col, wall_mat)
            obj["wall_id"] = wall["id"]
            obj["rooms"] = room_names
            obj["wall_length_mm"] = round(length * 1000)
            if wall.get("measuredLength"):
                obj["measured_length_mm"] = round(wall["measuredLength"] * 1000)

        for o in wall_openings:
            u = o["centerOffset"]
            obj = make_box(f"{o['kind'].capitalize()}_{o['id']}",
                           (sx + dx * u + ox, sy + dy * u + oy, o["sillHeight"] + o["height"] / 2),
                           (o["width"], t + 0.04, o["height"]), yaw, openings_col, ref_mat)
            obj.display_type = "WIRE"
            obj["kind"] = o["kind"]
            obj["width_mm"] = round(o["width"] * 1000)
            obj["height_mm"] = round(o["height"] * 1000)
            obj["sill_mm"] = round(o["sillHeight"] * 1000)
            obj["style"] = o.get("style") or "unknown"
            if o.get("hinge"):
                obj["hinge"] = o["hinge"]
            if o.get("opensOutward") is not None:
                obj["opens_outward"] = bool(o["opensOutward"])

    for col in data.get("columns", []):
        c = col["center"]
        if col.get("wallIds"):
            # Already formed by walls; add only a marker
            obj = bpy.data.objects.new(f"Column_{col['id']}", None)
            obj.empty_display_type = "CUBE"
            obj.empty_display_size = 0.5
            obj.location = (c["x"], c["y"], col["height"] / 2)
            obj.scale = (col["width"], col["depth"], col["height"])
            obj.rotation_euler = (0, 0, col["yaw"])
            columns_col.objects.link(obj)
        else:
            obj = make_box(f"Column_{col['id']}", (c["x"], c["y"], col["height"] / 2),
                           (col["width"], col["depth"], col["height"]), col["yaw"], columns_col, wall_mat)
        obj["kind"] = col["kind"]
        obj["width_mm"] = round(col["width"] * 1000)
        obj["depth_mm"] = round(col["depth"] * 1000)
        obj["source"] = col.get("source", "")

    for st in data.get("stairs", []):
        steps, riser, base = stair_steps(st)
        for i, (pts, top, landing) in enumerate(steps):
            slab = min(max(st.get("waist") or 0.15, 0.02), 1.0)
            z0 = base if st.get("under") == "solid" else max(base, top - (slab if landing else riser + slab))
            if top <= z0:
                continue
            (ax, ay), (bx, by), (cx, cy), (dx, dy) = pts
            obj = make_box(f"Stair_{st['id']}_{i + 1}", ((ax + cx) / 2, (ay + cy) / 2, (z0 + top) / 2),
                           (math.hypot(bx - ax, by - ay), math.hypot(dx - ax, dy - ay), top - z0),
                           math.atan2(by - ay, bx - ax), stairs_col, wall_mat)
            obj["stair"] = st["id"]

    for a in data.get("annotations", []):
        p = a["position"]
        empty = bpy.data.objects.new(f"Note_{a['number']}" if a["kind"] == "note" else f"Measure_{a['number']}", None)
        empty.empty_display_type = "SPHERE" if a["kind"] == "note" else "PLAIN_AXES"
        empty.empty_display_size = 0.1
        empty.location = (p["x"], p["y"], p["z"])
        empty["text"] = a.get("text", "")
        empty["photos"] = ",".join(a.get("photos", []))
        if a.get("distance"):
            empty["distance_mm"] = round(a["distance"] * 1000)
        notes_col.objects.link(empty)

    build_photo_cameras(data, os.path.dirname(os.path.abspath(scene_path)))

    print(f"Whitebox rebuilt: {len(data['rooms'])} rooms, {len(data['walls'])} walls, {len(data['openings'])} door/window openings")


if __name__ == "__main__":
    scene_path, out_path = resolve_paths()
    build(scene_path)
    if out_path:
        bpy.ops.wm.save_as_mainfile(filepath=out_path)
        print(f"Saved: {out_path}")

#!/usr/bin/env python3
"""VLA profile generator (AI-facing tool).

Takes a layout JSON + a folder of Lua scripts and emits a VoidLink .bin profile
archive (NSKeyedArchiver plist) that can be imported with:
    VoidLink -> OSC profiles -> Import

Usage:
    python3 tools/vla/gen_profile.py \
        --layout tools/vla/layout_yasuo.json \
        --scripts tools/vla/scripts \
        --template MoonPad/PresetConfigs/widgetTemplatesIPhone.bin \
        --out VoidLink/VLA-Profiles/Yasuo-VLA-iphone.bin
"""
import argparse, copy, json, os, plistlib
from plistlib import UID

REF_LONG_SIDE = 852.0   # must match layout.screen_ref.width
DEF_CMD = "NULL"        # template cmd that makes the widget a plain button view


def load_outer(path):
    top = plistlib.loads(open(path, "rb").read())
    objs = top["$objects"]
    root = objs[top["$top"]["root"].data]
    profiles = []
    for ref in root["NS.objects"]:
        o = objs[ref.data]
        raw = o["NS.data"] if isinstance(o, dict) else o
        profiles.append(plistlib.loads(bytes(raw)))
    return profiles


def profile_states(profile_arch):
    po = profile_arch["$objects"]
    pr = po[profile_arch["$top"]["root"].data]
    arr = po[pr["buttonStates"].data]
    out = []
    for ref in arr["NS.objects"]:
        o = po[ref.data]
        raw = o["NS.data"] if isinstance(o, dict) else o
        out.append(plistlib.loads(bytes(raw)))
    return out


class StateArch:
    def __init__(self, arch):
        self.arch = copy.deepcopy(arch)
        self.qo = self.arch["$objects"]
        self.root = self.qo[self.arch["$top"]["root"].data]

    def get_str(self, key):
        v = self.root.get(key)
        return self.qo[v.data] if isinstance(v, UID) else v

    def set_str(self, key, val):
        self.qo.append(val)
        self.root[key] = UID(len(self.qo) - 1)

    def set(self, key, val):
        self.root[key] = val

    def set_seqset(self, seqs):
        cls_uid = None
        for i, o in enumerate(self.qo):
            if isinstance(o, dict) and o.get("$classname") in ("NSSet", "NSMutableSet"):
                cls_uid = UID(i)
                break
        if cls_uid is None:
            self.qo.append({"$classname": "NSSet", "$classes": ["NSSet", "NSObject"]})
            cls_uid = UID(len(self.qo) - 1)
        refs = []
        for s in seqs:
            self.qo.append(int(s))
            refs.append(UID(len(self.qo) - 1))
        self.qo.append({"NS.objects": refs, "$class": cls_uid})
        self.root["sequenceSet"] = UID(len(self.qo) - 1)

    def dump(self):
        return plistlib.dumps(self.arch, fmt=plistlib.FMT_BINARY, sort_keys=False)


class ProfileArch:
    def __init__(self, arch):
        self.arch = copy.deepcopy(arch)
        self.po = self.arch["$objects"]
        self.pr = self.po[self.arch["$top"]["root"].data]

    def set_str(self, key, val):
        self.po.append(val)
        self.pr[key] = UID(len(self.po) - 1)

    def set(self, key, val):
        self.pr[key] = val

    def set_button_states(self, encoded_states):
        arr = self.po[self.pr["buttonStates"].data]
        existing = arr.get("NS.objects") or []
        # Some templates store each state as a plain NSData blob, others wrap it
        # in an archived NSMutableData object with a $class reference.
        first_obj = (self.po[existing[0].data] if isinstance(existing[0], UID) else existing[0]) if existing else None
        plain = isinstance(first_obj, (bytes, bytearray))
        if plain:
            arr["NS.objects"] = [bytes(b) for b in encoded_states]
            return
        cls = None
        for ref in existing:
            o = self.po[ref.data]
            if isinstance(o, dict) and "$class" in o:
                cls = o["$class"]
                break
        if cls is None:
            raise RuntimeError("no NSMutableData class in template profile")
        refs = []
        for b in encoded_states:
            self.po.append({"NS.data": b, "$class": cls})
            refs.append(UID(len(self.po) - 1))
        arr["NS.objects"] = refs

    def dump(self):
        return plistlib.dumps(self.arch, fmt=plistlib.FMT_BINARY, sort_keys=False)


def build_outer(profile_bytes_list):
    objs = ["$null", None]
    refs = []
    for b in profile_bytes_list:
        objs.append({"NS.data": b, "$class": None})
        refs.append(UID(len(objs) - 1))
    cls_data = len(objs)
    objs.append({"$classname": "NSMutableData", "$classes": ["NSMutableData", "NSData", "NSObject"]})
    cls_arr = len(objs)
    objs.append({"$classname": "NSMutableArray", "$classes": ["NSMutableArray", "NSArray", "NSObject"]})
    objs[1] = {"NS.objects": refs, "$class": UID(cls_arr)}
    for r in refs:
        objs[r.data]["$class"] = UID(cls_data)
    top = {"$version": 100000, "$archiver": "NSKeyedArchiver", "$top": {"root": UID(1)}, "$objects": objs}
    return plistlib.dumps(top, fmt=plistlib.FMT_BINARY, sort_keys=False)


def pos_str(x, y):
    return "{%.17g, %.17g}" % (x, y)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--layout", required=True)
    ap.add_argument("--scripts", required=True)
    ap.add_argument("--template", default="MoonPad/PresetConfigs/widgetTemplatesIPhone.bin")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    layout = json.load(open(args.layout, encoding="utf-8"))
    profiles = load_outer(args.template)
    base_profile = profiles[0]                    # "Default"
    states = profile_states(base_profile)

    def find_state(cmd, alias=None):
        for a in states:
            sa = StateArch(a)
            if sa.get_str("name") == cmd and (alias is None or sa.get_str("alias") == alias):
                return a
        raise RuntimeError("template state not found: %s/%s" % (cmd, alias))

    tpl_round = find_state("OSCA")
    tpl_square = find_state("MLEFT")
    tpl_wasd = find_state("WASDPAD")
    tpl_folder = find_state("FOLDER", "=widgets")

    ref_w = float(layout["screen_ref"]["width"])
    scale = ref_w / REF_LONG_SIDE  # 1.0 by definition; kept for clarity
    def factor(pt):
        return pt / ref_w * 10000.0

    folder_cfg = layout.get("folder")
    widgets = layout["widgets"]
    folder_seq = 0
    children = [w for w in widgets if w.get("in_folder") and folder_cfg]
    encoded = []
    seq = 1
    for w in widgets:
        if w["type"] == "legacy":
            sa = StateArch(tpl_wasd)
            sa.set("autoDockTimer", 10)
        else:
            shape = w.get("shape", "round")
            sa = StateArch(tpl_round if shape == "round" else tpl_square)
            sa.set("name", DEF_CMD)
            sa.set_str("name", DEF_CMD)
            sa.set_str("alias", w.get("alias", w["id"]))
            sa.set_str("widgetShape", shape)
            sp = os.path.join(args.scripts, w["script"])
            script = open(sp, encoding="utf-8").read()
            sa.set_str("vluaScript", script)
        if w["type"] == "legacy":
            sa.set_str("name", w["cmd"])
            sa.set_str("alias", w.get("alias", w["id"]))
        sa.set("buttonType", 1)
        sa.set("sequence", seq)
        sa.set("parentSequence", folder_seq if (w.get("in_folder") and folder_cfg) else -1)
        sa.set("folded", False)
        sa.set("isHidden", False)
        sa.set("revealMode", 0)
        sa.set("buttonMode" if "buttonMode" in sa.root else "slideMode", 2)
        sa.set("mouseButtonAction", 0)
        sa.set("autoTapInterval", 0)
        sa.set_seqset([])
        x, y = w["position"]
        sa.set_str("position", pos_str(x, y))
        if w["type"] == "legacy":
            wpt, hpt = w["size_pt"]
            sa.set("widthFactor", factor(wpt))
            sa.set("heightFactor", factor(hpt))
        else:
            shape = w.get("shape", "round")
            if shape == "round":
                d = float(w["size_pt"][0])
                sa.set("widthFactor", factor(d))
                sa.set("heightFactor", factor(d))
            else:
                wpt, hpt = w["size_pt"]
                sa.set("widthFactor", factor(wpt))
                sa.set("heightFactor", factor(hpt))
        encoded.append((seq, sa.dump()))
        seq += 1

    if folder_cfg:
        fa = StateArch(tpl_folder)
        fa.set_str("alias", folder_cfg.get("alias", "收起"))
        fa.set("sequence", folder_seq)
        fa.set("parentSequence", -1)
        fa.set("autoDockTimer", 0)            # never auto-hide
        fa.set("folded", False)
        fa.set("isHidden", False)
        fa.set("slideMode", 1)                # slideAndHold, same as template top-level folder
        child_seqs = []
        seq = 1
        for w in widgets:
            if w.get("in_folder") and folder_cfg:
                child_seqs.append(seq)
            seq += 1
        fa.set_seqset(child_seqs)
        fx, fy = folder_cfg["position"]
        fa.set_str("position", pos_str(fx, fy))
        fw, fh = folder_cfg["size_pt"]
        fa.set("widthFactor", factor(fw))
        fa.set("heightFactor", factor(fh))
        fa.set_str("widgetShape", "square")
        encoded.insert(0, (folder_seq, fa.dump()))

    pa = ProfileArch(base_profile)
    pa.set_str("name", layout["name"])
    pa.set("isSelected", True)
    pa.set("unfoldedExclusiveFolderSequence", -1)
    pa.set_button_states([b for _, b in encoded])
    profile_bytes = pa.dump()

    out_bytes = build_outer([profile_bytes])
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    open(args.out, "wb").write(out_bytes)
    print("wrote %s (%d bytes), %d widgets" % (args.out, len(out_bytes), len(encoded)))


if __name__ == "__main__":
    main()

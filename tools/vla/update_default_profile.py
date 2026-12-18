#!/usr/bin/env python3
"""Put the Yasuo VLA layout into the built-in 'Default' profile of a bundled template.

Reads a VoidLink profile template (raw bplist or Apple-LZ4 VLPR container),
replaces the buttonStates of the first 'Default' profile with the widgets from
layout JSON + Lua scripts, keeps every other template profile untouched, and
writes a raw bplist that VoidLink's ProfileFileContainer accepts directly.

Usage:
  python3 tools/vla/update_default_profile.py \
      --layout tools/vla/layout_yasuo.json \
      --scripts tools/vla/scripts \
      --template VoidLink/PresetConfigs/widgetTemplatesIPhone.bin \
      --out VoidLink/PresetConfigs/widgetTemplatesIPhone.bin
"""
import argparse, json, os, plistlib, struct, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_profile as gp


def apple_lz4_decode(payload: bytes) -> bytes:
    out = bytearray()
    i = 0
    while i < len(payload):
        magic = payload[i:i + 4]
        i += 4
        if magic == b'bv4$':
            break
        if magic == b'bv41':
            dec, enc = struct.unpack_from('<II', payload, i)
            i += 8
            block = payload[i:i + enc]
            i += enc
            p = 0
            start = len(out)
            while p < len(block):
                tok = block[p]; p += 1
                lit = tok >> 4
                if lit == 15:
                    while True:
                        b = block[p]; p += 1; lit += b
                        if b != 255:
                            break
                out.extend(block[p:p + lit]); p += lit
                if p >= len(block):
                    break
                off = block[p] | (block[p + 1] << 8); p += 2
                ml = (tok & 15) + 4
                if (tok & 15) == 15:
                    while True:
                        b = block[p]; p += 1; ml += b
                        if b != 255:
                            break
                if off == 0 or off > len(out):
                    raise ValueError("bad LZ4 offset %d at %d" % (off, len(out)))
                src = len(out) - off
                for _ in range(ml):
                    out.append(out[src]); src += 1
            if len(out) - start != dec:
                raise ValueError("LZ4 block size mismatch: %d != %d" % (len(out) - start, dec))
        elif magic == b'bv4-':
            size, = struct.unpack_from('<I', payload, i); i += 4
            out.extend(payload[i:i + size]); i += size
        else:
            raise ValueError("unknown Apple LZ4 block magic %r" % magic)
    return bytes(out)


def unpack_profile_container(data: bytes) -> bytes:
    if data[:4] == b'VLPR':
        version, comp = data[4], data[5]
        if version != 1:
            raise ValueError("unsupported VLPR version %d" % version)
        orig = struct.unpack('<Q', data[6:14])[0]
        payload = data[14:]
        if comp == 0:
            raw = payload
        elif comp == 2:
            raw = apple_lz4_decode(payload)
        else:
            raise ValueError("unsupported VLPR compression %d (use raw bplist or Apple LZ4)" % comp)
        if len(raw) != orig:
            raise ValueError("VLPR length mismatch %d != %d" % (len(raw), orig))
        return raw
    return data


def build_yasuo_states(layout, scripts_dir, base_profile_arch):
    """Mirrors gen_profile.main()'s widget/state construction, returning encoded states."""
    states = gp.profile_states(base_profile_arch)

    def find_state(cmd, alias=None):
        for a in states:
            sa = gp.StateArch(a)
            if sa.get_str("name") == cmd and (alias is None or sa.get_str("alias") == alias):
                return a
        raise RuntimeError("template state not found: %s/%s" % (cmd, alias))

    tpl_round = find_state("OSCA")
    tpl_square = find_state("MLEFT")
    tpl_wasd = find_state("WASDPAD")
    tpl_folder = None
    for a in states:
        sa = gp.StateArch(a)
        if sa.get_str("alias") == "=widgets" and "FOLDER" in sa.get_str("name"):
            tpl_folder = a
            break
    if tpl_folder is None:
        raise RuntimeError("template folder =widgets not found")

    ref_w = float(layout["screen_ref"]["width"])

    def factor(pt):
        return pt / ref_w * 10000.0

    folder_cfg = layout.get("folder")
    widgets = layout["widgets"]
    folder_seq = 0
    encoded = []
    seq = 1
    for w in widgets:
        if w["type"] == "legacy":
            sa = gp.StateArch(tpl_wasd)
            sa.set("autoDockTimer", 10)
        else:
            shape = w.get("shape", "round")
            sa = gp.StateArch(tpl_round if shape == "round" else tpl_square)
            sa.set("name", gp.DEF_CMD)
            sa.set_str("name", gp.DEF_CMD)
            sa.set_str("alias", w.get("alias", w["id"]))
            sa.set_str("widgetShape", shape)
            script = open(os.path.join(scripts_dir, w["script"]), encoding="utf-8").read()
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
        sa.set_str("position", gp.pos_str(x, y))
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
        fa = gp.StateArch(tpl_folder)
        fa.set_str("alias", folder_cfg.get("alias", "收起"))
        fa.set("sequence", folder_seq)
        fa.set("parentSequence", -1)
        fa.set("autoDockTimer", 0)
        fa.set("folded", False)
        fa.set("isHidden", False)
        fa.set("slideMode", 0)
        child_seqs = [i + 1 for i, w in enumerate(widgets) if w.get("in_folder") and folder_cfg]
        fa.set_seqset(child_seqs)
        fx, fy = folder_cfg["position"]
        fa.set_str("position", gp.pos_str(fx, fy))
        fw, fh = folder_cfg["size_pt"]
        fa.set("widthFactor", factor(fw))
        fa.set("heightFactor", factor(fh))
        fa.set_str("widgetShape", "square")
        encoded.insert(0, (folder_seq, fa.dump()))

    return [b for _, b in encoded]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--layout", required=True)
    ap.add_argument("--scripts", required=True)
    ap.add_argument("--template", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    layout = json.load(open(args.layout, encoding="utf-8"))
    raw = unpack_profile_container(open(args.template, "rb").read())
    top = plistlib.loads(raw)
    objs = top["$objects"]
    root = objs[top["$top"]["root"].data]
    profiles = []
    for ref in root["NS.objects"]:
        o = objs[ref.data]
        blob = o["NS.data"] if isinstance(o, dict) else o
        profiles.append(plistlib.loads(bytes(blob)))
    if not profiles:
        raise RuntimeError("template has no profiles")
    base = profiles[0]
    po = base["$objects"]; pr = po[base["$top"]["root"].data]
    name = po[pr["name"].data] if isinstance(pr.get("name"), plistlib.UID) else pr.get("name")
    if name != "Default":
        raise RuntimeError("first profile is %r, expected Default" % name)

    encoded_states = build_yasuo_states(layout, args.scripts, base)
    pa = gp.ProfileArch(base)
    pa.set_button_states(encoded_states)
    pa.set("unfoldedExclusiveFolderSequence", -1)
    pa.set("isSelected", True)
    profile_blobs = [pa.dump()] + [plistlib.dumps(x, fmt=plistlib.FMT_BINARY, sort_keys=False) for x in profiles[1:]]
    out_bytes = gp.build_outer(profile_blobs)
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    open(args.out, "wb").write(out_bytes)
    print("updated %s: Default -> %d widgets (%d bytes total)" % (args.out, len(encoded_states), len(out_bytes)))


if __name__ == "__main__":
    main()

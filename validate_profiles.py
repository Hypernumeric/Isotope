#!/usr/bin/env python3
"""Test-only validation harness for profiles/games.json (Issue #2).

Trusted allowlists live HERE (application code), not in the profile file.
The profile may only reference identifiers from these sets.
Standard library only. Exit 0 = all cases pass.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent

# Trusted application-code allowlists (not self-authorizing).
ALLOW_RUNNERS = {"winehq-staging-11.18"}
ALLOW_RENDERERS = {"dxmt", "dxvk"}
ALLOW_VARIANTS = {"deathwing-dxmt-816090", "dow4-dxmt-2272360"}
ALLOW_AUDIO_DLLS = {"xaudio2_7"}
ALLOW_AUDIO_POLICIES = {"native-then-builtin"}
GAME_KEYS = {"appid", "runner", "optimize", "legacyFallback", "audio"}
ROOT_KEYS = {"schema", "games"}
OPTIMIZE_KEYS = {"renderer"}
AUDIO_KEYS = {"dll", "policy"}
UINT32_MAX = 0xFFFFFFFF


def validate(doc):
    """Return list of diagnostic strings; empty = valid."""
    errs = []
    if not isinstance(doc, dict):
        return ["document is not an object"]
    root_extra = set(doc) - ROOT_KEYS
    if root_extra:
        errs.append(f"root: unknown keys {sorted(root_extra)}")
    schema = doc.get("schema")
    if not isinstance(schema, int) or isinstance(schema, bool) or schema != 1:
        errs.append("schema must be the integer 1")
    if "defaults" in doc:
        errs.append("global defaults must not force renderer for unlisted games")
    games = doc.get("games")
    if not isinstance(games, list):
        errs.append("games must be a list")
        return errs
    seen = set()
    for i, g in enumerate(games):
        if not isinstance(g, dict):
            errs.append(f"game {i}: not an object")
            continue
        extra = set(g) - GAME_KEYS
        if extra:
            errs.append(f"game {i}: unknown keys {sorted(extra)}")
        appid = g.get("appid")
        if not isinstance(appid, int) or isinstance(appid, bool):
            errs.append(f"game {i}: appid must be an integer")
        elif not (1 <= appid <= UINT32_MAX):
            errs.append(f"game {i}: appid must be a positive UInt32")
        elif appid in seen:
            errs.append(f"game {i}: duplicate appid {appid}")
        else:
            seen.add(appid)
        runner = g.get("runner")
        if not isinstance(runner, str) or runner not in ALLOW_RUNNERS:
            errs.append(f"game {i}: runner {runner!r} not a string or not allowlisted")
        opt = g.get("optimize")
        renderer = None
        if opt is not None:
            if not isinstance(opt, dict) or set(opt) - OPTIMIZE_KEYS:
                errs.append(f"game {i}: optimize keys invalid")
            else:
                renderer = opt.get("renderer")
                if not isinstance(renderer, str) or renderer not in ALLOW_RENDERERS:
                    errs.append(f"game {i}: renderer {renderer!r} not a string or not allowlisted")
        fb = g.get("legacyFallback")
        if fb is not None:
            if not isinstance(fb, str) or fb not in ALLOW_VARIANTS:
                errs.append(f"game {i}: legacyFallback {fb!r} not a string or not allowlisted")
            elif ".." in fb or fb.startswith("/"):
                errs.append(f"game {i}: legacyFallback must not traverse")
            elif not fb.endswith("-" + str(appid)):
                errs.append(f"game {i}: legacyFallback {fb!r} does not belong to appid {appid}")
        aud = g.get("audio")
        if aud is not None:
            if not isinstance(aud, dict) or set(aud) - AUDIO_KEYS:
                errs.append(f"game {i}: audio keys invalid")
            else:
                if not isinstance(aud.get("dll"), str) or aud.get("dll") not in ALLOW_AUDIO_DLLS:
                    errs.append(f"game {i}: audio dll {aud.get('dll')!r} not a string or not allowlisted")
                if not isinstance(aud.get("policy"), str) or aud.get("policy") not in ALLOW_AUDIO_POLICIES:
                    errs.append(f"game {i}: audio policy {aud.get('policy')!r} not a string or not allowlisted")
                if aud.get("policy") and renderer != "dxmt":
                    errs.append(f"game {i}: audio policy requires a dxmt optimize entry")
        if fb is not None and renderer != "dxmt":
            errs.append(f"game {i}: legacyFallback requires a dxmt optimize entry")
        if renderer is not None and renderer != "dxmt" and (fb is not None or aud is not None):
            errs.append(f"game {i}: {renderer} optimize cannot carry fallback or audio")
    return errs


def gate_applies(entry, dxmt_enabled, dxvk_disabled):
    """A dxmt profile authorizes the optimized route only when DXMT is
    enabled and DXVK is disabled; it never forces renderer selection."""
    opt = entry.get("optimize") or {}
    if opt.get("renderer") != "dxmt":
        return False
    return bool(dxmt_enabled) and bool(dxvk_disabled)


def audio_applies(entry, builtin_selected, appid, dll_present):
    """Conditional audio requires successful builtin DXMT selection, a
    matching AppID and an existing XAudio2 DLL."""
    aud = entry.get("audio")
    if not aud:
        return False
    if appid != entry.get("appid"):
        return False
    return bool(builtin_selected) and bool(dll_present) and aud.get("policy") == "native-then-builtin"


CASES = []


def case(name):
    def deco(fn):
        CASES.append((name, fn))
        return fn
    return deco


def load():
    return json.loads((ROOT / "profiles/games.json").read_text())


@case("valid profile + gates")
def t_valid():
    doc = load()
    errs = validate(doc)
    assert not errs, errs
    by = {g["appid"]: g for g in doc["games"]}
    assert set(by) == {816090, 2272360}
    assert gate_applies(by[816090], True, True)
    assert not gate_applies(by[816090], True, False)
    assert not gate_applies(by[816090], False, True)
    assert audio_applies(by[816090], True, 816090, True)
    assert not audio_applies(by[816090], False, 816090, True)
    assert not audio_applies(by[816090], True, 816090, False)
    assert not audio_applies(by[2272360], True, 2272360, True)


@case("duplicate appid")
def t_duplicate():
    doc = load()
    doc["games"].append(dict(doc["games"][0]))
    assert any("duplicate" in e for e in validate(doc))


@case("unsupported runner")
def t_unsupported_runner():
    doc = load()
    doc["games"][0]["runner"] = "winehq-staging-11.19"
    assert any("not allowlisted" in e for e in validate(doc))


@case("invalid variant id")
def t_invalid_variant():
    doc = load()
    doc["games"][0]["legacyFallback"] = "mystery-dxmt-1"
    assert any("legacyFallback" in e for e in validate(doc))


@case("arbitrary command")
def t_arbitrary_command():
    doc = load()
    doc["games"][0]["cmd"] = "rm -rf /"
    assert any("unknown keys" in e for e in validate(doc))


@case("path traversal")
def t_path_traversal():
    doc = load()
    doc["games"][0]["legacyFallback"] = "../../etc/passwd"
    assert any("legacyFallback" in e for e in validate(doc))


@case("conflicting policies")
def t_conflicting_policy():
    doc = load()
    doc["games"][0]["audio"] = {"dll": "xaudio2_7", "policy": "native-then-builtin", "extra": 1}
    assert any("audio keys" in e for e in validate(doc))
    doc2 = load()
    doc2["games"][0]["audio"] = {"dll": "xaudio2_7", "policy": "native-then-builtin"}
    doc2["games"][0]["optimize"] = None
    assert any("requires a dxmt" in e for e in validate(doc2))


@case("unrelated-game inheritance")
def t_unrelated_inheritance():
    doc = load()
    assert "defaults" not in doc
    by = {g["appid"]: g for g in doc["games"]}
    assert 12345 not in by
    assert not gate_applies({}, True, False)
    assert not audio_applies({}, True, 12345, True)


@case("audio with foreign appid rejected")
def t_audio_foreign_appid():
    doc = load()
    by = {g["appid"]: g for g in doc["games"]}
    assert not audio_applies(by[816090], True, 2272360, True)


@case("schema true rejected")
def t_schema_true():
    doc = load()
    doc["schema"] = True
    assert any("schema" in e for e in validate(doc))


@case("schema version 2 rejected")
def t_schema_v2():
    doc = load()
    doc["schema"] = 2
    assert any("schema" in e for e in validate(doc))


@case("root-level allow and cmd rejected")
def t_root_keys():
    doc = load()
    doc["allow"] = ["x"]
    doc["cmd"] = "ls"
    errs = validate(doc)
    assert any("root" in e for e in errs), errs


@case("appid zero rejected")
def t_appid_zero():
    doc = load()
    doc["games"][0]["appid"] = 0
    assert any("positive UInt32" in e for e in validate(doc))


@case("array runner gives diagnostic")
def t_array_runner():
    doc = load()
    doc["games"][0]["runner"] = ["winehq-staging-11.18"]
    errs = validate(doc)
    assert any("runner" in e for e in errs), errs


@case("dxvk optimize with fallback and audio rejected")
def t_dxvk_with_fallback():
    doc = load()
    doc["games"][0]["optimize"] = {"renderer": "dxvk"}
    errs = validate(doc)
    assert any("cannot carry fallback" in e for e in errs), errs


@case("foreign legacy fallback rejected")
def t_foreign_fallback():
    doc = load()
    doc["games"][0]["legacyFallback"] = "dow4-dxmt-2272360"
    assert any("does not belong" in e for e in validate(doc))


@case("array renderer gives diagnostic")
def t_array_renderer():
    doc = load()
    doc["games"][0]["optimize"] = {"renderer": []}
    errs = validate(doc)
    assert any("renderer" in e for e in errs), errs


@case("array audio dll gives diagnostic")
def t_array_audio_dll():
    doc = load()
    doc["games"][0]["audio"] = {"dll": [], "policy": "native-then-builtin"}
    errs = validate(doc)
    assert any("audio dll" in e for e in errs), errs


@case("object audio policy gives diagnostic")
def t_object_audio_policy():
    doc = load()
    doc["games"][0]["audio"] = {"dll": "xaudio2_7", "policy": {}}
    errs = validate(doc)
    assert any("audio policy" in e for e in errs), errs


@case("legacy fallback without optimize rejected")
def t_fallback_without_optimize():
    doc = load()
    doc["games"][0]["optimize"] = None
    errs = validate(doc)
    assert any("legacyFallback requires" in e for e in errs), errs


def run():
    failed = 0
    for name, fn in CASES:
        try:
            fn()
            print(f"ok   {name}")
        except AssertionError as exc:
            print(f"FAIL {name}: {exc}")
            failed += 1
        except Exception as exc:  # a probe that raises is itself a failure
            print(f"FAIL {name}: raised {type(exc).__name__}: {exc}")
            failed += 1
    print("all cases pass" if not failed else f"{failed} case(s) failed")
    return failed


if __name__ == "__main__":
    sys.exit(1 if run() else 0)
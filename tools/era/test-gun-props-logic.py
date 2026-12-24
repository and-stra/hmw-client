#!/usr/bin/env python3
"""Offline unit test of the v9 reference logic (fix-gun-props, weapon.cpp).

The rules of `reference_for` / `peek_reference`, the repair in `use_mwx_models` and the comparison in
`probe_weapon_models` are transcribed 1:1 and driven through the cases a real run produces, with a
fake asset pool (a slot array + the DB name -> slot map, so a pointer and a name are separate things):

  A. first map: the reference is recorded AFTER our own swap (the def shows the mwx_ copy)
  B. map 2: a transient slot was freed and refilled, but the def points at the resident mwx_ copy -> clean
  C. map 2: the def points at a TRANSIENT stock model; its slot was freed, refilled with a prop, and the
     stock model came back in a NEW slot -> MISMATCH, the repair re-resolves it -> clean
  C2. the same case without the repair: still a MISMATCH (the v8 hole: the prop's slot is "in the pool",
      so v8's model_in_pool() said fine and even recorded the prop's name)
  D. map 3: a map zone ships its own def (new def pointer) -> the reference is re-taken, no false mismatch
  E. map 3: our own replacement ran again before the probe -> clean
  F. the view model's first material becomes the cat camo -> MISMATCH

    python tools\\era\\test-gun-props-logic.py       exit 0 = all cases as expected
"""

import sys


class Pool:
    """slots hold names; db maps a name to the slot it currently lives in"""

    def __init__(self):
        self.slots = {}
        self.db = {}
        self.next_slot = 0

    def add(self, name):
        slot = self.next_slot
        self.next_slot += 1
        self.slots[slot] = name
        self.db[name] = slot
        return slot

    def free(self, slot):
        name = self.slots.pop(slot, None)
        if name is not None and self.db.get(name) == slot:
            del self.db[name]

    def refill(self, slot, name):
        """the next map's asset takes the freed memory (it is NOT in the db under the old name)"""
        self.slots[slot] = name

    def resolve(self, name):
        """DB_FindXAssetHeader(name) -> the slot the name lives in now (None when no zone has it)"""
        return self.db.get(name)

    def name_at(self, slot):
        return self.slots.get(slot)


class Refs:
    def __init__(self):
        self.refs = {}

    def reference_for(self, name, def_ptr):
        ref = self.refs.get(name)
        fresh = False
        if ref is None or ref["def"] != def_ptr:
            ref = {"def": def_ptr, "vm": [None, None], "material": None}
            self.refs[name] = ref
            fresh = True
        return ref, fresh

    def peek(self, name, def_ptr, slot):
        ref = self.refs.get(name)
        if ref is None or ref["def"] != def_ptr:
            return None
        return ref["vm"][slot]


def read_name(pool, slot):
    """model_name(): the name at that pointer, empty when the pointer holds nothing"""
    return pool.name_at(slot) or ""


def repair(pool, current_slot, wanted_name):
    """the fix: re-resolve the reference name; keep the pointer when the name has no asset now"""
    slot = pool.resolve(wanted_name) if wanted_name else None
    return slot if slot is not None else current_slot


def probe(refs, pool, def_name, def_ptr, vm_slots, material_slot):
    ref, fresh = refs.reference_for(def_name, def_ptr)
    bad = 0
    for i, slot in enumerate(vm_slots):
        if slot is None:
            continue
        current = read_name(pool, slot)
        if not current:
            bad += 1                      # pointer is not a model of the pool any more
            continue
        if ref["vm"][i] is None:
            ref["vm"][i] = current         # first sight of this def object: record
        elif not fresh and ref["vm"][i] != current:
            bad += 1                       # in the pool, but the wrong model -> the v8 hole
    material = read_name(pool, material_slot)
    if material:
        if ref["material"] is None:
            ref["material"] = material
        elif not fresh and ref["material"] != material:
            bad += 1
    return bad


def main():
    failures = []
    pool = Pool()
    stock_slot = pool.add("wpn_h1_asl_ak47_vm")     # the stock model, in the map's transient zone
    mwx_slot = pool.add("mwx_wpn_h1_asl_ak47_vm")   # our resident copy
    desert = pool.add("camo_h1_desert")
    cat = pool.add("camo_h1_cat")
    refs = Refs()
    def_ptr = 0x1000

    # A. first map, the def was swapped to the mwx_ copy before the probe
    vm = [mwx_slot, None]
    if probe(refs, pool, "h1_ak47_mp", def_ptr, vm, desert) != 0:
        failures.append("A: the first map must be clean")
    if refs.refs["h1_ak47_mp"]["vm"][0] != "mwx_wpn_h1_asl_ak47_vm":
        failures.append("A: the reference must be the model AFTER our swap")

    # B. map 2: a transient slot is freed and refilled, the def still points at the resident copy
    pool.free(stock_slot)
    pool.refill(stock_slot, "me_woodcrateclosed")
    if probe(refs, pool, "h1_ak47_mp", def_ptr, vm, desert) != 0:
        failures.append("B: a resident mwx_ copy must not mismatch")

    # C. a def whose model is a TRANSIENT stock model (no mwx_ copy): first map records it
    transient = pool.add("wpn_h1_smg_mp5_vm")
    vm2 = [transient, None]
    if probe(refs, pool, "h1_mp5_mp", 0x3000, vm2, desert) != 0:
        failures.append("C0: the first map of a transient model must be clean")
    # map 2: its slot is freed, the next map reuses the memory for a prop, the stock model is back in a
    # NEW slot (its own zone loaded again)
    pool.free(transient)
    pool.refill(transient, "me_woodcrateclosed")
    new_transient = pool.add("wpn_h1_smg_mp5_vm")
    # C2: without the fix the probe must still see it (the prop's slot is in the pool)
    if probe(refs, pool, "h1_mp5_mp", 0x3000, [transient, None], desert) == 0:
        failures.append("C2: a slot refilled with another model must be a MISMATCH (the v8 hole)")
    # C: with the fix (repair before the probe)
    wanted = refs.peek("h1_mp5_mp", 0x3000, 0)
    repaired = repair(pool, transient, wanted)
    if pool.name_at(repaired) != "wpn_h1_smg_mp5_vm":
        failures.append("C: the repair must land on the stock model again, got %r" % pool.name_at(repaired))
    if probe(refs, pool, "h1_mp5_mp", 0x3000, [repaired, None], desert) != 0:
        failures.append("C: after the repair the probe must be clean")

    # D. map 3: a map zone ships its own def -> new def pointer -> the reference is re-taken
    if probe(refs, pool, "h1_ak47_mp", 0x4000, vm, desert) != 0:
        failures.append("D: a reloaded def must re-take its reference")
    if refs.refs["h1_ak47_mp"]["def"] != 0x4000:
        failures.append("D: the reference must follow the new def object")

    # E. our own replacement ran again before the probe -> clean
    if probe(refs, pool, "h1_ak47_mp", 0x4000, vm, desert) != 0:
        failures.append("E: our own replacement must not be a mismatch")

    # F. the material side: the view model's first material becomes the cat camo
    if probe(refs, pool, "h1_ak47_mp", 0x4000, vm, cat) == 0:
        failures.append("F: a changed view-model material must be a MISMATCH (the cat camo)")

    if failures:
        print("FAIL")
        for f in failures:
            print("  -", f)
        return 1

    print("PASS - A first map, B resident copy, C transient repaired, C2 refilled slot is a mismatch "
          "(the v8 hole), D reloaded def, E our replacement, F material change")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#pragma once

// SIDE-FIX-4 (22 Dec 2026): one switch for the client code that touches weapon attachments and
// attachment tags, so a probe run can turn each part off and tell the engine's own mount apart
// from ours. Bits (dvar `mwx_attach_hooks`, default all on):
//   1  use_mwx_models            weapon def gunModel/worldModel -> the mwx_ copies
//   2  XModelGetBoneIndex hook   the tag_weapon_right / tag_knife_attach fallback (0x5C82B0)
//   4  use_mw2_thermal_model     attachment model pointers -> the MW2 thermal model
//   8  def attachment edits      add_attachment/remove_attachment (kit rows, level defs, DB detour)
//   16 heartbeat swap            heartbeat attachment models + the per-gun heartbeat variants
namespace attach_probe
{
	enum hook_bits : int
	{
		hook_mwx_models = 1,
		hook_bone_index = 2,
		hook_thermal_model = 4,
		hook_def_attachments = 8,
		hook_heartbeat = 16,
		hook_all = 31,
	};

	bool enabled(int bit);
}

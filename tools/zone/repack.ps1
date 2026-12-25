#Requires -Version 5.1
<#
    repack.ps1 - build our two content zones from dumps of HMW's zones.

        powershell -File tools\zone\repack.ps1                     # dump (if missing) + build both
        powershell -File tools\zone\repack.ps1 -Zone hmw_weapons   # one zone
        powershell -File tools\zone\repack.ps1 -NoDump             # use the existing dumps
        powershell -File tools\zone\repack.ps1 -ForceDump          # re-dump every source zone
        powershell -File tools\zone\repack.ps1 -Clean              # wipe the generated sources first
        powershell -File tools\zone\repack.ps1 -NoBuild            # stop after the merged CSV

    Pipeline per zone: dumps of the source zones (GAME\dump\<zone>) -> part files
    (GAME\zone_source\<zone>\<part>.csv, one per content group) -> merged, de-duplicated CSV
    (GAME\zone_source\<zone>.csv) -> x64zt -buildzone -> GAME\zone\<zone>.ff/.pak.

    Every existing <zone>.ff/.pak is backed up in place as .bak-<stamp> before the build; nothing is
    deleted. The dumps and the built zones are game-derived and never go into a repo - only this
    script, the part table and the docs do (docs\subsystems\zones.md).

    Zone plan (docs\history\zone-load-stall.md, QUEUE-7): the engine loads at most 9
    fastfiles with a map that streams imagefile48, so our content has to live in as few zones as
    possible: 6 HMW + hmw_weapons + hmw_gameplay = 8, + the loaded mod = 9.
#>
[CmdletBinding()]
param(
    [ValidateSet('hmw_weapons', 'hmw_gameplay', 'mwx_ui', 'mwx_gameplay', 'mwx_attachments', 'mwx_mw2_rifles', 'mwx_mw2_smg_lmg_sniper', 'mwx_mw2_secondaries', 'mwx_weapons', 'mwx_factions')]
    [string[]]$Zone = @('hmw_weapons', 'hmw_gameplay'),
    [string]$GameDir = '',
    [switch]$NoDump,
    [switch]$ForceDump,
    [switch]$Clean,
    [switch]$NoBuild,
    [switch]$DryRun,
    # Z3: build the 4 content zones together: merge all of them first, place every duplicate in the
    # earliest zone (today's winning data), later zones keep a reference row, then build all.
    # PARKED (Z3-1): x64zt builds a zone self-contained - a material needs its techset BUILT in the
    # same zone, so a cross-zone data move splits the closure and the build fails
    # (handoff\BLOCKED-Z3-1.md). The zones are built one by one (no -Place). Do not delete the code:
    # Z3c (leaf-only dedup) and a closure-aware placement build on it. Note for whoever re-enables it:
    # a moved asset's data must come from the winner PART's dump, not from the winner zone's tree
    # (Copy-Source keeps the first part's copy, which can be a different version than the row).
    [switch]$Place,
    # ZONE-5: drop assets another loaded zone defines. OFF: the CAC rows of the MWR weapons
    # need our copies (the stock zone's weapon has no name row), so dropping them breaks them.
    [switch]$DropDuplicates,
    # ZCHECK-2: names listed here (`type/name  # reason`, one per line, same file zone-check
    # reads) are kept even when another loaded zone defines them.
    [string]$AllowList = '',
    # Z4: build the per-gun transient model zones from tools\zone\transients.csv, drop those models
    # from the startup zones and set hasTransientModels on their weapon defs (see transients.py).
    [switch]$Transients,
    # Z4 step 3 (Z3c): an image/xanim that several of the given zones build lives in the earliest
    # one; the later zones keep a reference row. Leaves only (no dependency closure).
    [switch]$DedupLeaves,
    # S2 (25 Dec): the port armies' bodies, heads and hands as character transients - build them
    # with tools\zone\factions-transients.py, merge their rows into the engine list and drop the
    # resident copies from mwx_factions (tools\zone\factions-exclude.tsv).
    [switch]$FactionsTransients,
    # S2 pilot: only these armies get files (delta,pmcmw3), the others stay resident.
    [string]$FactionsArmies = ''
)

$ErrorActionPreference = 'Stop'

# --- part table: one part per content group, so new content is a new part -------------------
# filter values: 'weapon' (weapon rows), 'weapon+attachment', 'ui' (material, image, localize), 'all'
$PARTS = @{
    hmw_weapons  = @(
        @{ part = 'hmw_dlc'; source = 'hmw_nightshade'; filter = 'weapon+attachment'
           note = 'the HMW DLC weapons and attachments with their dependency closure; the all-parts build (4,525 rows) did not finish in 52 min in WCAP-3, so the UI-only assets are added as their own part when they are known' }
        # WEAPONS-1 (N17): the CAC icons (weapon_cm901, weapon_iw5acr, ...) and the WEAPON_* names
        # of the HMW DLC weapons. No weapon asset references them (only the CAC Lua and the
        # statstable do), so the weapon closure of hmw_dlc never pulled them; -match is
        # case-insensitive, so '^weapon_' takes the weapon_* materials and the WEAPON_* strings.
        # WEAPONS-1 (3 Dec): plus the other menu icons that only nightshade has: the EMP grenade
        # and Trophy System CAC icons (equipment_*), the axe icons and two emblems.
        @{ part = 'hmw_dlc_ui'; source = 'hmw_nightshade'; filter = 'ui'
           include = '^(weapon_[a-z0-9]+|h2m_weapon_[a-z0-9]+|equipment_(trophy|emp_grenade)|hud_icon_axe|menu_axe|em_st_31[45])$'
           note = 'CAC icons (weapon_*, h2m_weapon_*) and names (WEAPON_*) of the HMW DLC content; F8: the FMG9 icon is h2m_weapon_fmg9 (HMW 1.6.x renamed it), so the old pattern left it a checkerboard' }
        @{ part = 'mwr_dlc'; source = 'hmw_mwr_weapons'; filter = 'weapon'; exclude = '^h1_melee'
           note = 'MWR stock DLC guns (XM-LAR, BOS14, Lynx, MAC-10, Fang 45, PK-PSD9, Bered, Kamchatka, S-Tac, Prokolot, BR9)' }
        @{ part = 'mwr_melee'; source = 'hmw_mwr_weapons'; filter = 'weapon'; include = '^h1_melee'
           note = 'MWR stock DLC melee weapons. W2-b (QUEUE-16): their textures are STREAMED images; x64zt dumpasset image <name> patch_common_mp -dump_streamed_image writes streamed_images\<name>.h1Image + <name>_streamN.pixels, which must be staged in dump\hmw_mwr_weapons\streamed_images (the bare images\<name>.h1Image headers are dropped by Copy-Source, and the imagefile pak must be regenerated: delete %LOCALAPPDATA%\zonetool\h1\hmw_weapons.pak.streams after adding them)' }
        # WEAPONS-1 (3 Dec): the CAC builds an MWR sniper as <gun>_mp + the furniture kit's scope
        # attachment. HMW ships barrettscope/m21scope/m40a3scope (hmw_smg) but no loaded zone has
        # these three, so the Dragunov, R700 and S-Tac failed with "Unknown attachment". No zone
        # to dump them from: the JSON (an H1 dump in the old zonetool format, converted to the
        # current one: stringArray1/2 -> hideTags/showTags, waFields -> fields, plus the new
        # fields with as50scope's values) is staged from the archive. Their models are
        # the per-weapon transient ones (mp_vm_*/mp_wm_*), referenced by name like HMW's scopes.
        @{ part = 'mwr_scopes'; source = 'mwr_scopes'; filter = 'weapon+attachment'
           stage = '2026-12-03_weapons1-zone\mwr_scopes'
           note = 'scope attachments of the MWR Dragunov, R700 and S-Tac (H1 JSON staged from the archive)' }
        # QUEUE-19 part 4c: the Sarsaparilla model. The jun6 def names the bottle's model, but the stock
        # mp_vm/mp_wm_meleejun6_base_tr zones carry a distinct broken_bottle_2 model. Both transient
        # zones are dumped flat into dump\weapon_models; their CSVs list the black materials as
        # references (`material,,m/...`), which only works while patch_common_mp is loaded - in a match
        # it is not, so the bottle's surfaces had no material and rendered invisible (CHECKPOINT-Q19-shots).
        # The two view-model materials and the two images they use are now dumped from patch_common_mp
        # into dump\weapon_models and added as built rows here; the world model's _no_alpha material too.
        # $DEF_RENAMES below points h1_meleejun6_mp at the _2 models.
        @{ part = 'mwr_melee_models_vm'; source = 'mp_vm_meleejun6_base_tr'; filter = 'all'
           exclude = '^mp_vm_meleejun6_base_tr$'
           extra = @('material,m/mtl_wpn_melee_broken_bottle_black', 'material,m/mtl_wpn_melee_broken_bottle_inner_black',
                     'image,mtl_wpn_melee_broken_bottle_black_col', 'image,~mtl_wpn_melee_broken_bottle_~c4fe0da3')
           note = 'Sarsaparilla view model (wpn_h1_melee_broken_bottle_2_vm + surfaces; the black materials and their images are built here)' }
        @{ part = 'mwr_melee_models_wm'; source = 'mp_wm_meleejun6_base_tr'; filter = 'all'
           exclude = '^mp_wm_meleejun6_base_tr$'
           extra = @('material,m/mtl_wpn_melee_broken_bottle_black_no_alpha',
                     'image,mtl_wpn_melee_broken_bottle_black_col', 'image,~mtl_wpn_melee_broken_bottle_~c4fe0da3')
           note = 'Sarsaparilla world model (wpn_h1_melee_broken_bottle_2_npc + surfaces; the black _no_alpha material is built here)' }
        # QUEUE-19 part 4b: the MAC-10 lobby camo material without the reflection techset
        # ($MATERIAL_FIXES below), so the CAC preview shades it like the XM-LAR.
        @{ part = 'mwr_fixes'; source = 'hmw_mwr_weapons'; filter = 'all'
           include = '^m/mtl_wpn_h1_smg_mac10_(patch|rail)_camo$'
           note = 'MAC-10 lobby camo materials (part 4b: patch_camo gets the XM-LAR camo techset and no reflectionRa)' }
        # 6 Dec: the real Fang 45 / S-TAC models (stock transients) with their stock materials and
        # streamed textures (patch_common_mp is not loaded in a match). Staged by
        # tools\zone\stage-stock-models.ps1; the models stream from our transients (transients.csv),
        # the materials/images stay resident here. $DEF_RENAMES points the two defs at the models.
        @{ part = 'mwr_stock_models'; source = 'mwr_stock_models'; filter = 'all'
           note = 'real Fang 45 / S-TAC models + materials + streamed images (stage-stock-models.ps1)' }
        # GUNS (25 Dec): the four MWR patch guns HMW's patch_common_mp replacement drops - PKM
        # (h1_feblmg), Ranger (h1_junsho), D-25S (h1_febsnp) and .44 Magnum (h1_janpst). Their defs,
        # phys collmaps, materials (incl. the mc/ camo family of the Magnum), the streamed textures,
        # the sound aliases, the loaded sound container h1_dlc_wpn, the anims the defs name and the
        # techset tree the materials compile against live in work\dump\mwr_feb_guns (staged by
        # work\guns\stage-guns.py: the transient dumps of mp_vm/mp_wm_<ref>_base_tr + the
        # patch_common_mp dump). The models stay TRANSIENT: the defs carry hasTransientModels and the
        # stock mp_vm/mp_wm_<ref>_base_tr zones + patch_common_mp.asslist provide them
        # (transients.csv rows, mode stock). The zone's asset list is additions only.
        @{ part = 'mwr_feb'; source = 'mwr_feb_guns'; filter = 'all'
           note = 'PKM / Ranger / D-25S / .44 Magnum: defs, materials, streamed textures, sounds, anims (models transient)' }
        # QUEUE-19 part 9: the AW exo crossbow moves out of its own (unloaded) hmw_aw_weapons zone
        # into hmw_weapons - the startup list stays at 8 fastfiles. Only the base def and its
        # models/fx/sounds/scope images; the acog/reflex attachments are already in hmw_dlc.
        @{ part = 'aw_crossbow'; source = 'hmw_aw_weapons'; filter = 'all'
           # CP1-CROSSBOW-2 (21 Dec): mtl_iron_sights_color stays a row of this part. The crossbow's
           # rim no longer uses it (m/mtl_crossbow_ring_col, see the ring step and $MATERIAL_FIXES),
           # but HMW's own MP40/MORS and stock H1 models still name it, so it must not leave the zone
           # (keeping is the default; a vanished name stops the build).
           include = '^(iw5_exocrossbow_mp|vfx/explosion/frag_grenade_default|wep_shared_gray_swatch_col|weapon_red_cross_background|m/mtl_iron_sights_color|emblem_temp_col|.*crossbow.*)$'
           references = @('xmodel,,viewhands_tf141')
           # QUEUE-19 part 9 icons: rendered by tools\weapon-icons\make-icons.ps1 into the dump's
           # images\ + materials\ (not in the dumped zone manifest, so listed here).
           extra = @('image,wpn_iw5_exocrossbow_icon_cac', 'image,wpn_iw5_exocrossbow_icon_header',
                     'image,wpn_iw5_exocrossbow_icon_hud', 'material,wpn_iw5_exocrossbow_icon_cac',
                     'material,wpn_iw5_exocrossbow_icon_header', 'material,wpn_iw5_exocrossbow_icon_hud',
                     # QUEUE-19 4c: the model surfaces have hashed names, so the `.*crossbow.*` include
                     # dropped them and both crossbow models rendered without geometry (no first-person
                     # model in game, CHECKPOINT-Q19-shots). The .xsb files are in the dump already.
                     'xmodelsurfs,010296ab_3f739e8a_100',
                     'xmodelsurfs,4e571682_0c7feae6_100', 'xmodelsurfs,4e571682_7ea1c721_100',
                     'xmodelsurfs,4e571682_b9ed472c_101', 'xmodelsurfs,4e571682_eaebb97c_100',
                     'xmodelsurfs,4e571682_f71c7803_100')
           note = 'AW exo crossbow (QUEUE-19 part 9): the def, models, fx, sounds, scope images and the rendered CAC/header/HUD icons; the MWR hands model stays a reference (it lives in the loaded stock zones)' }
        # F1 (6 Dec): the AW crossbow has ONE def, but the class builder still builds
        # `<ref>_mp_<attachment>` for a class with an optic -> a name with no asset, the give failed
        # and the player kept the secondary. One def per sight kit the CAC offers (acog, reflex,
        # holo, thermal - the view model has tag_acog_2/tag_red_dot/tag_eotech/tag_thermal_scope
        # and no silencer tag). Generated, never by hand:
        #   python tools\zone\gen-crossbow-variants.py --write
        # Camos need no def (the engine strips `_camoNNN`; the model has m/mtl_crossbow_camo).
        # 6 Dec (late): REMOVED. The clones were the plain crossbow def renamed, so a class with an
        # optic got the crossbow with its built-in sight and no optic model. The def's own
        # attachments ["acog","reflex"] let the engine compose iw5_exocrossbow_mp_acog/_reflex like
        # any H1 gun (optic model on tag_acog/tag_reflex, hideTags hide tag_sight_front_on). The
        # models carry those tags since the workbench refit (F:\hmw-workbench\tools\fit-crossbow-tags.ps1).
        # @{ part = 'crossbow_variants'; source = 'crossbow_variants'; filter = 'weapon' }
        # QUEUE-19 part 4c: BLOCKED - the stock jun6 zones carry a distinct broken_bottle_2 model,
        # but its materials (m/mtl_wpn_melee_broken_bottle_black*) and images live in the stock
        # patch_common_mp, not in any dumped source. Parts + def rename are prepared but disabled
        # until the material/image closure is dumped (CHECKPOINT-Q19-4c2).
        # ZONE-4 case (c): the killstreaks live here now, so hmw_gameplay can stay out of the
        # startup list (the rebuilt hmw_gameplay is what the startup stall kept pointing at).
        @{ part = 'killstreaks'; source = 'hmw_dlc_killstreaks'; filter = 'weapon+attachment'
           note = 'HMW DLC killstreaks (advanced UAV, AH-6, airdrop traps, little bird, reaper, remote sentry)' }
    )
    hmw_gameplay = @(
        @{ part = 'killstreaks'; source = 'hmw_dlc_killstreaks'; filter = 'weapon+attachment'
           note = 'HMW DLC killstreaks (advanced UAV, AH-6, airdrop traps, little bird, reaper, remote sentry)' }
        @{ part = 'factions'; source = 'hmw_dlc_factions'; filter = 'all'
           note = 'HMW DLC factions / team emblems (no weapon pulls them, so every row is listed)' }
    )
}

# Z3 (REPLY-Z3-2): 7 content zones replace HMW's 8 weapon/content zones. The order is today's load
# order (hmw_killstreak > hmw_attachments > hmw_ar1 > hmw_smg > hmw_shotgun > hmw_rangers >
# hmw_weapons > hmw_dlc_factions), so a name that lives in more than one zone still resolves to the
# same copy as today. Our current hmw_weapons parts (the Q19 fixes) stay in the LAST weapon zone
# (mwx_weapons = hmw_rangers + our parts), exactly like today, and each zone is self-contained (a
# 1153 MB zone does not load: BLOCKED-Z3-2).
$PARTS['mwx_attachments'] = @(
    @{ part = 'attachments'; source = 'hmw_attachments'; filter = 'all'
       note = 'every attachment asset of HMW (Z3)' }
    # W4 (7 Dec): the MWR thermal attachments (thermalmwr + m60e4/rpd/saw) on MW2's textured model;
    # MWR's own is untextured as shipped. This zone loads after the stock patch zones, so its copy wins.
    @{ part = 'thermal_mwr'; source = 'mwx_fixes'; filter = 'all'; include = '^thermalmwr'
       note = 'W4: MWR thermal attachments use attach_h2_thermal_vm (gen-mwx-fixes.py)' }
    # ATTACH-FIT-1 (22 Dec, decision 6): the tac knife of Beretta 393/FMG9/Glock/PP2000/TMP - copies
    # of tacknifem9 (stat-only), tools\zone\gen-tacknife-copies.py.
    @{ part = 'tacknife_copies'; source = 'mwx_tacknife'; filter = 'all'
       note = 'ATTACH-FIT-1: 5 tacknifem9 copies for the HMW pistols without one' }
    # PT-FIX-3 follow-up item 2: the 5 weapon parts whose *_camo has no _<element> variant
    # (h2_m1014 stock/handguard/ironsight, h2_bolo_knife, weapon_honeybadger_360), 40 materials
    # made by tools\zone\gen-missing-elements.py. Built here (small zone) instead of mwx_weapons.
    # PT-FIX-3 follow-up 4: the elemental camos are removed; this part is off (REMOVALS-2.md).
    # @{ part = 'missing_elemental_camos'; source = 'mwx_camos2'; filter = 'all'
    #    note = 'elemental camo materials of the 5 parts gen-elemental-camos.py missed' }
    # NIGHT2-MODES (23 Dec): AW Uplink presentation for Gridiron (ball, both goal models, the
    # 6 vfx, the gamemode_ball carry weapon, the uplink sounds). Target zone chosen by size and by
    # precedent: mwx_attachments is the smallest startup zone that already carries techsets + fx +
    # xmodels (26/18/39) and it is loaded in every match; mwx_weapons is taken by the SIDE worker
    # tonight and mwx_gameplay is excluded by the task. Stage prep: tools\zone\audit-aw-uplink.py.
    # NIGHT3-MODES (23 Dec): ON. The two gaps the audit named are closed - the models now carry
    # their geometry (the AW zonetool dumps it with `dumpasset xmodelsurfs * common_mp --target h1`,
    # 545 surfaces; tools\zone\stage-aw-uplink.py stages the 10 a model names, 7 models) and no AW
    # techset ships (all 31 materials point at a loaded H1 techset). Stage: work\stage\aw_uplink
    # (214 rows, 157 zone assets, 103 MB). zone-check: 0 collisions, 0 duplicates with the 8 startup
    # zones. Build and test in the same session (handoff\READY-NIGHT3-MODES-1.md): the AW-FINISH F2
    # class (0xC0000005 at 0x1406AE7C5 on match start) came from a model whose materials did not
    # resolve, so the first build needs a match before it is merged.
    @{ part = 'aw_uplink'; source = 'aw_uplink'; stage = 'aw_uplink'; filter = 'all'
       note = 'AW Uplink presentation (NIGHT2/3-MODES): ball + goal models with surfaces, 6 vfx, carry weapon, sounds' }
)
$PARTS['mwx_gameplay'] = @(
    # PT-FIX round 2 (10 Dec): prop hunt's madprops models (maps\mp\gametypes\_hodgepodge_ph.gsc
    # populateproplist) are in the stock patch_common_mp zone HMW replaced, so no loaded zone had
    # them. tools\zone\stage-stock-props.py walks each model's closure (xmb -> surfaces -> materials
    # -> images) into GAME\dump\stock_props. Adding only.
    @{ part = 'stock_props'; source = 'stock_props'; filter = 'all'
       note = 'prop-hunt madprops models with their surfaces, materials and images (stock patch_common_mp)' }
    # PT-FIX round 2 (10 Dec): the stock melee sounds and a few fx HMW drops. tools\zone\stage-stock-gameplay.py
    # dumps each alias and its audio (loaded_sound) plus the fx, into work\dump\stock_gameplay.
    @{ part = 'stock_gameplay'; source = 'stock_gameplay'; filter = 'all'
       note = 'stock melee sounds (alias + loaded_sound) and 3 fx from patch_common_mp' }
    # CF3-VISUAL (17 Dec): shared map fx/water/blood/impact images that exist only in the unloaded
    # HMW usermap zones (map materials name them; the engine drew its default red/black texture on
    # fx sprites, flares, decals and water splashes). Stage: tools\zone\stage-fx-images.py --write.
    @{ part = 'stock_fx_images'; source = 'stock_fx_images'; filter = 'all'
       note = 'shared map fx/water/blood/impact images from HMW usermaps (CLEAN-FIX-2 image-6/11/12/13/14)' }
    # PT-FIX round 2 (10 Dec): the missing-asset names that exist in no zone of this install (the
    # referencing content is HMW's or the engine's). Stand-ins staged by
    # tools\zone\stage-baseline-assets.py into work\dump\baseline_assets (adding only): two are the
    # real asset under the name the engine asks for (the smoke trail with the fx/ prefix dropped,
    # the melee alias), the rest reuse the closest shipped asset (vehicle explosion / black smoke
    # trail / white square glow / the AW map zones' water fx / the stock metal + emitter sounds),
    # and vehicle_apache is HMW's pavelow model. The manifest carries every row.
    @{ part = 'baseline_assets'; source = 'baseline_assets'; filter = 'all'
       note = 'stand-ins for the missing-asset names no zone ships (adding only)' }
    # 10 Dec: HMW's mp/factiontable.csv names mp_spawn_<faction>/mp_victory_<faction> for every
    # faction but HMW never shipped those aliases (only the stock MWR ones exist). MW3 has them in
    # localized_common_mp as <prefix>_spawn_music/<prefix>_victory_music; stage-faction-stings.py
    # (IW5 zonetool dump) extracts the mp3s, converts them to flac and writes the H1 aliases.
    @{ part = 'faction_stings'; source = 'faction_stings'; filter = 'all'
       note = 'HMW faction spawn/victory stings from MW3 localized_common_mp' }
    # WAW-ARMIES (22 Dec): the WaW factions' own music and announcer lines. WaW keeps its MP
    # music and voices as streamed .wav in the .iwd files (sound/Stream/Music/mp, sound/voiceovers,
    # sound/battlechatter); the aliases live in its localized map zones. stage-waw-armies-sound.py
    # reads the alias table from the H1 dump of the converted zones (the patched wawport carries
    # the streamed file names), converts the audio to flac and writes `waw_spawn_<ref>` /
    # `waw_victory_<ref>` / `waw_defeat` plus the `<prefix>1mc_<event>` announcer sets for the
    # UW_/JW_/RW_/GW_ prefixes factions.cpp puts in the table's voice column.
    @{ part = 'waw_armies_sound'; source = 'waw_armies_sound'; filter = 'all'
       note = 'WaW armies: per-faction spawn/victory/defeat music and announcer lines (UW_/JW_/RW_/GW_1mc_*)' }
    # AW-LAST A4 + EVENING-1 E1 + AW-FINISH F2: PARKED - the staged set (4 fx + 2 models + their AW
    # techsets) built and passed the asset gate (63 adds), but every match start died in the H1
    # renderer (0xC0000005 at 0x1406AE7C5, before the first frame). Bisect (handoff\DONE-EVENING-1-a4.md):
    # the sentry model with its surfaces ALONE and the 6 AW techsets ALONE crash it; the suitcase model,
    # the images and the 4 fx were green apart. F2 shipped the green subset (GREEN_ONLY in
    # stage-aw-stock-gaps.py: 35 rows, no sentry, no techsets, no materials) and it still crashed at
    # the same address on greenband war - with the 4 fx left out too (31 rows), so the suitcase model
    # is the crash: its materials are the ones that name the AW techsets, and a model whose materials
    # do not resolve kills the load-complete walk. Re-enable only after a re-export with H1 data
    # (x64zt); handoff\BLOCKED-AW-FINISH-F2.md has the two dumps.
    # C4 (15 Dec): re-enabled with the staged vertexdecls (full set: models, surfaces, materials, techsets).
    @{ part = 'aw_stock_gaps'; source = 'aw_stock_gaps'; stage = 'aw_stock_gaps'; filter = 'all'
       note = 'AW stock gaps that exist in AW common_mp (4 fx, suitcase + sentry models, 27 images, AW techsets + vertexdecls)' }
    # PT-FIX item E (10 Dec): PARKED - the AW maps' own models/materials need the AW techsets
    # (m_l_sm_..._s1), which the H1 renderer crashes on (mp_dam 0xC0000005 at 0x1406DC397, the
    # first build that shipped them). tools\zone\stage-aw-map-assets.py + the dumps stay for a
    # future task; the fx-only variant was not verified either (its fx pull the same materials).
    # @{ part = 'aw_map_assets'; source = 'aw_map_assets'; filter = 'all'
    #    note = 'AW map assets no loaded zone has (item E): models/surfaces/materials/images/fx per AW map' }
    # N28 (10 Dec): the MWR-style CAC icons of HMW's four guns whose icon images are HMW's own
    # (weapon_cm901/m320/mp412/p226; re-rendered by render-hmw-icons.ps1, gen-mwx-fixes.py writes
    # the image + 2d material as mwx_weapon_*). mwx_factions (their old home) cannot be rebuilt
    # (N41), so they ship here; the client's use_mwx_icons points the statstable icon column at
    # them when the material is loaded.
    @{ part = 'hmw_icon_extra'; source = 'mwx_fixes'; filter = 'all'; include = '^mwx_weapon_(cm901|m320|mp412|p226|l118a)$'
       note = 'MWR-style CAC icons of the CM901/M320/MP412/P226 (N28) and the L118A (N30): image + 2d material' }
    @{ part = 'killstreaks_base'; source = 'hmw_killstreak'; filter = 'all'
       note = 'HMW killstreak content (Z3)' }
    # our killstreaks part is already inside the hmw_weapons list below
    @{ part = 'killstreaks'; source = 'hmw_dlc_killstreaks'; filter = 'weapon+attachment'
       note = 'HMW DLC killstreaks (Z3)' }
    # Z4 step 3: the hmw_rangers character content (476 MB uncompressed) moved out of mwx_weapons,
    # which was over the 900 MB cap with it. It is the "Rangers" soldier content, not sniper rifles.
    @{ part = 'rangers'; source = 'hmw_rangers'; filter = 'all'
       note = 'HMW Rangers character content (Z4 step 3: moved out of mwx_weapons for the size cap)' }
    # PT-FIX item 0/2 (8 Dec): the whole HMW DLC killstreak zone. The killstreaks part above is
    # weapon+attachment only, so every non-weapon asset of hmw_dlc_killstreaks was left out: the
    # announcer voice sets of the five HMW factions (battlechatter/<af|dl|fr|ic|pc>/... loaded_sound +
    # their sound aliases - the reason there was no announcer in a match), the medal splash images
    # (medal_*_earned), the compass/dpad icons, the remote turret / little bird / airdrop trap models
    # and the attack_lb_mp vehicle. The source zone is 263 MB (sound data in the .pak), so `all` is
    # the whole zone and its closure; nothing of it is in a stock zone (bin\zone-gap.ps1).
    @{ part = 'killstreaks_media'; source = 'hmw_dlc_killstreaks'; filter = 'all'
       note = 'PT-FIX: everything else of HMW DLC killstreaks - faction announcer voices, medal images, killstreak models, vehicles' }
    # PT-FIX item 3 (8 Dec): the killstreak-earned splashes of `mp/splashtable.csv` (kind
    # `killstreak_splash`, e.g. "Advanced UAV", "Sentry Gun", "AH6 Overwatch") name an IMAGE
    # `dpad_killstreak_<x>`; HMW ships only the same-named MATERIAL, so the popup drew the broken
    # default art instead of the icon. gen-splash-icons.py copies each material's colour map into an
    # image of that name (staged dump `splash_icons`, 16 rows). The 10 splash images with no
    # same-named material (compass_objpoint_*, the stock medal_*_earned rows, 4 dpad) are HMW's own
    # stock art and are not in this install; the LUI draws its own art for those `splash` rows.
    @{ part = 'splash_icons'; source = 'splash_icons'; filter = 'all'
       note = 'PT-FIX: the dpad killstreak splash icons (images named dpad_killstreak_*, art from the same-named materials)' }
    # MODES (25 Dec 2026): the mode item set, loaded in every era. The throwing knife is what All or
    # Nothing, Hunted, Sticks and Stones and Infected hand out; it ships only in hmw_smg (HMW's own
    # zone, era hmw) and in mwx_mw2_smg_lmg_sniper (era mw2), so era mwr - which loads neither - had
    # no knife and those three modes were hidden there. mwx_gameplay is one of the four shared zones
    # every era loads (src\client\component\era_zones.cpp list_for: mwx_ui, mwx_gameplay,
    # mwx_attachments, mwx_factions), so the knife moves here and the modes are the same in every era
    # (user rule, 25 Dec). Two rows, the same two mwx_mw2_smg_lmg_sniper has: the def and the CAC
    # icon; the models are the engine's transient ones, as they are for the MWR guns.
    # MODESAME: the build of this zone is Claude's (GAME folder); it is the one thing the MWR
    # visibility of aon / hunted / sas waits for.
    @{ part = 'mode_items'; source = 'hmw_smg'; filter = 'all'; include = '^(iw9_throwknife|h2_icon_throwknife)'
       note = 'MODES: the throwing knife (a mode item, not class content) in the shared zone, so every era has it' }
)
$PARTS['mwx_mw2_rifles'] = @(
    @{ part = 'ar1'; source = 'hmw_ar1'; filter = 'all'
       note = 'HMW assault rifles + launchers (Z3)' }
)
$PARTS['mwx_mw2_smg_lmg_sniper'] = @(
    @{ part = 'smg'; source = 'hmw_smg'; filter = 'all'
       note = 'HMW SMGs, LMGs, snipers (Z3)' }
)
$PARTS['mwx_mw2_secondaries'] = @(
    @{ part = 'shotgun'; source = 'hmw_shotgun'; filter = 'all'
       note = 'HMW shotguns, pistols, machine pistols (Z3)' }
)
$PARTS['mwx_weapons'] = @($PARTS['hmw_weapons'])
# PT-FIX item 0 (8 Dec): the rest of hmw_nightshade that the hmw_dlc / hmw_dlc_ui parts left out:
# 513 viewmodel xanims (the ADS anims of the HMW DLC gun optics), 353 materials, 259 images (the DLC
# gun textures, streamed), 240 loaded_sound + 210 sound aliases, 76 xmodelsurfs / 42 xmodels (AS50,
# MSR, D25S scope + DLC NPC models), one fx and one physcollmap. A `filter = 'all'` part is not
# possible: with all 4,525 nightshade rows the buildzone link phase did not finish in 52 min (WCAP-3,
# docs\subsystems\zones.md). The row list is the zone-gap output with the material/sound dependency
# closure, generated by script (never by hand):
#   python tools\zone\gen-gap-part.py --gap <zone-gap.tsv> --dump <dump> --source hmw_nightshade
#       --types xanim,material,image,loaded_sound,sound,xmodelsurfs,xmodel,fx,phys_collmap
#       --out <GAME>\zone_source\mwx_weapons\nightshade_rest.txt
$PARTS['mwx_weapons'] += @{ part = 'nightshade_rest'; source = 'hmw_nightshade'; filter = 'all'; include = '^$'
    extraFile = 'zone_source\mwx_weapons\nightshade_rest.txt'
    note = 'PT-FIX: the nightshade assets no loaded zone had (viewmodel anims, DLC gun textures/materials, DLC NPC models)' }
#
# PT-FIX round 2 (10 Dec): the four sniper reticle variants HMW never shipped.
# mtl_ret_h1_{099,239,246,248}_sniper are asked for by the MWR snipers (missing-asset log), and HMW
# ships the _reflex variant of each: same techset and reticle image, only the background image differs
# (ret_h1_reddot_background_col -> _solid_col). Generated from the _reflex JSONs (no hand edits).
$PARTS['mwx_weapons'] += @{ part = 'reticle_sniper'; source = 'mwx_fixes'; filter = 'all'; include = '^$'
    extra = @('material,mtl_ret_h1_099_sniper', 'material,mtl_ret_h1_239_sniper',
              'material,mtl_ret_h1_246_sniper', 'material,mtl_ret_h1_248_sniper')
    note = 'the 4 sniper reticle variants HMW never shipped (from their _reflex material)' }
# 7 Dec: elemental camos (Ice ... Toxic Waste) for the MWR guns: one flow-camo material per MWR camo material
# and element (X_camo -> X_<element>, the camo table's suffix); HMW made them only for its MW2 guns.
# PT-FIX-3 follow-up 4 (user decision 9 Dec): the elemental camos are removed, so their materials
# and images leave the zones (reports\REMOVALS-2.md, removals-approved.txt). Undo: uncomment.
# $PARTS['mwx_weapons'] += @{ part = 'elemental_camos'; source = 'mwx_camos'; filter = 'all'
#     note = 'elemental camo materials of the MWR guns (gen-elemental-camos.py)' }
# PT-FIX-2 (8 Dec): the AW exo crossbow's camo material is m/mtl_crossbow_camo, which
# gen-elemental-camos.py does not cover (it walks mtl_wpn_h1_* only), so every elemental camo asked
# the engine for a material no zone had -> the default (checkerboard). Same recipe as the MWR guns.
# PT-FIX-3 follow-up 4: the elemental camos are removed, so the crossbow's element materials go too.
# $PARTS['mwx_weapons'] += @{ part = 'crossbow_camos'; source = 'mwx_crossbow_camos'; filter = 'all'
#     note = 'elemental camo materials of the AW exo crossbow (gen-crossbow-camos.py)' }
# W8 (7 Dec): the MWR AK-47 view model was the giant dark-red plane. The stock def (h1_ak47_mp, in the
# loaded patch_common_mp) names wpn_h1_asl_ak47_vm_camo / _npc_camo, but the engine loads the PATCH
# transients (mp_vm/wm/lm_ak47_base_p_tr: the zone loader prefers the _p_tr file of the same name), and
# those carry the RENAMED models wpn_h1_asl_ak47_vm_patch_camo / _npc_patch_camo / _lobby_patch (the
# patch_common_mp.asslist entry maps only those hashes). The base models were therefore never streamed
# and the game drew its missing-model stand-in (trim_char_f_1_1, getnumparts = 2). A def with the patch
# names does not win (a weapon def from a later zone does not replace the loaded one), so the three
# stock transient zones are carried resident here, like mwr_melee_models_*: the models are found in a
# loaded zone before any transient is requested (verified in game, sheet h1_ak47 bare + 3 camos).
$PARTS['mwx_weapons'] += @(
    @{ part = 'mwr_ak47_models_vm'; source = 'mp_vm_ak47_base_tr'; filter = 'all'
       exclude = '^mp_vm_ak47_base_tr$'
       note = 'W8: the AK-47 view model (wpn_h1_asl_ak47_vm_camo + _wet_camo and their surfaces), resident so the engine never needs the renamed patch transient' }
    @{ part = 'mwr_ak47_models_wm'; source = 'mp_wm_ak47_base_tr'; filter = 'all'
       exclude = '^mp_wm_ak47_base_tr$'
       note = 'W8: the AK-47 world model (wpn_h1_asl_ak47_npc_camo + _wet_camo and their surfaces)' }
    @{ part = 'mwr_ak47_models_lm'; source = 'mp_lm_ak47_base_tr'; filter = 'all'
       exclude = '^mp_lm_ak47_base_tr$'
       note = 'W8: the AK-47 lobby model (wpn_h1_asl_ak47_lobby + its surface, the CAC preview)' }
)
# W1-W3 (7 Dec, REPLY-Q20-2b): the attachment tags are added to COPIES of the stock models under an
# `mwx_` name and carried resident here; the client swaps every weapon def's gunModel/worldModel
# pointer to the copy at level setup (src/client/component/weapon.cpp, use_mwx_models). A model with
# the stock name always loses to the streamed transient zone (a same-name asset never wins,
# docs/subsystems/zones.md), so the copies must not use the stock names. Source: work\dump\q20_mwx (the
# models tagged with the workbench, renamed mwx_<name> by work\q20-gather-models.ps1).
$PARTS['mwx_weapons'] += @(
    @{ part = 'mwr_w1w3_models'; source = 'q20_mwx'; filter = 'all'; keepTransientRows = $true
       note = 'W1-W3: the tagged (heartbeat / thermal scope / silencer / M40A3 scope) mwx_ copies of the W1-W3 gun models. The part manifest must list each model''s `xmodelsurfs` rows too (tools\zone\mwx-part-manifest.ps1): an xmodel-only manifest builds the models without surfaces and the game draws the missing-model plane (h2 guns, 7 Dec)' }
)
$PARTS['mwx_factions'] = @(
    @{ part = 'factions'; source = 'hmw_dlc_factions'; filter = 'all'
       note = 'HMW DLC factions / team emblems (Z3)' }
    # F4 (6 Dec): the Arab/OpFor faction viewhands model (viewhands_h1_arab_desert_mp_camo, stock
    # hmw_patch_common_mp) references m/mtl_viewmodel_arab_opfor_glove, which no zone in this install
    # has -> the hands rendered with the missing material (the playtest's "red hands"). The material
    # is a copy of the working Henchmen glove (hmw_dlc_factions, images non-streamed and in this
    # zone); the model reference stays as it is.
    @{ part = 'arab_glove'; source = 'mwx_fixes'; filter = 'all'; exclude = '^(thermalmwr|(mwx_)?h2m_weapon_)'
       note = 'F4: the missing Arab faction glove material (copy of the Henchmen glove, same techset family)' }
    # 7 Dec: HMW's h2m_weapon_* CAC icons (MW2 camera angle) re-rendered in the MWR style; same material
    # names as HMW's, so this last zone's copy replaces them (gen-mwx-fixes.py, render-hmw-icons.ps1).
    @{ part = 'hmw_icons'; source = 'mwx_fixes'; filter = 'all'; include = '^(mwx_)?h2m_weapon_'
       note = 'MWR-style CAC icons for the HMW MW2 guns' }
    # X19 tail (11 Dec): the engine asks for com_plasticcase_<faction> as the carepackage of a
    # faction; HMW ships the MWR/MW2 cases but not the AW ones. Renamed copies of HMW's own
    # (delta -> atlas, same length; africa -> sentinel, the name inside is ignored by the build).
    @{ part = 'aw_faction_boxes'; source = 'aw_faction_boxes'; filter = 'all'
       note = 'the AW factions carepackage cases (renamed copies of com_plasticcase_delta/africa)' }
    # SIDE-DAY2 item 2 (23 Dec): the WaW armies' own art. Two parts of this zone (the faction art
    # zone, never a zone of its own):
    #   waw_factions - the four factions' flag/HUD icons (hudicon_*_ctf_flag + _soft, _carry, _x,
    #     _map_grey, _war, headicon_*, hudicon_neutral, headicon_dead; 68 rows, 762 KB), staged by
    #     tools\waw-port\gen-waw-flags.py.
    #   waw_bodies - 20 bodies + 20 heads (4 armies x 5 classes) + 6 viewhands models, 454 rows,
    #     102.0 MB staged / 53.9 MB as a built part, staged by tools\waw-port\stage-waw-bodies.py +
    #     stage-waw-soldier-images.py + fix-waw-materials.py + fix-waw-statebits.py. The costume
    #     rows armies.cpp adds name these models: nothing else references them, so a missing part
    #     is a missing asset on spawn (check: mwx-logs\missing-assets.log).
    # OC-FACTIONS2 (25 Dec): these two parts now live in their own zone, mwx_factions_waw (WaW maps
    # are parked, not dead), built by tools\zone\factions-rebuild.py - NOT by this script: it needs
    # the WaW materials' techset stateinfo in the zone, which this part table does not stage.
    # Running `repack.ps1 -Zone mwx_factions` as it stands puts the 490 WaW rows back into the zone.
    @{ part = 'waw_factions'; source = 'mwx_factions_waw'; filter = 'all'
       note = 'WaW armies: the four factions flag/HUD icons (hudicon_*_ctf_flag[_soft], headicon_*)' }
    @{ part = 'waw_bodies'; source = 'mwx_factions_waw_bodies'; filter = 'all'
       note = 'WaW armies: 20 bodies + 20 heads + 6 viewhands (the costume rows in armies.cpp name them)' }
    # DAY3-SIDE item 2 (23 Dec): the AW soldiers of the 30 AW ports - Atlas and Sentinel. AW's MP
    # soldier is assembled from items, but AW ships complete faction bodies and heads: Atlas
    # `atlas_pmc_*` (seoul: 4 bodies, 4 heads, one per weapon class where AW has one), Sentinel
    # `sentinel_body_a/b/c` + `sentinel_head_a/b/c` (sanfran), the 1P hands (`viewmodel_base_viewhands`
    # already ships in common_mp; `viewhands_player_sentinel` is staged). 339 rows, 337.0 MB staged
    # (287.4 MB textures, 49.1 MB the 5 LODs of the 15 models), staged by
    # tools\zone\stage-aw-soldiers.py from the AW zonetool dump (`--target h1`, all LODs, all
    # materials rewritten onto loaded H1 character techsets - an AW techset has no
    # technique/vertexdecl/cso). The costume rows armies.cpp adds name these models, so a missing
    # part is a missing asset on spawn (check: mwx-logs\missing-assets.log).
    @{ part = 'aw_soldiers'; source = 'aw_soldiers'; filter = 'all'
       note = 'AW soldiers: Atlas/Sentinel bodies + heads per class and the Sentinel viewhands' })
    # PT-FIX item E (11 Dec): the AW maps' own fx (explosions, sparks, trails) were in no loaded
    # zone. The fx-only part: the .fxe binaries reference materials that the map zone already
    # carries. The models/materials of item E stay parked - the AW materials need AW techsets and
    # the H1 renderer crashes on them (reports\OVERNIGHT-10DEC.md).
    $PARTS['mwx_gameplay'] += @{ part = 'aw_map_fx'; source = 'aw_map_fx'; filter = 'all'
       note = 'the AW maps fx no loaded zone has (item E, fx only)' }
    # AW-FIX-2 (11 Dec): the AW maps' 2d UI materials no loaded zone has - the per-map
    # `dpad_killstreak_<map>` killstreak icons (+ _inactive/_static), the railgun HUD pieces
    # (mp_dam's killstreak) and `charged_shot_reticle`. They come from the AW zones on `2d_s1`; the
    # staged JSONs are rewritten to H1's `2d` and no 2d_s1 is staged (AW-FIX-2-2: our 2d_s1 copy won
    # over the maps' own and had a null technique - the match-start crash, see $MATERIAL_FIXES).
    # The images come from the same AW map dumps. `dpad_killstreak_dam_static` exists in no AW zone:
    # a copy of dpad_killstreak_dam.
    # Staged by tools\zone\stage-aw-map-assets.py + the row list zone_source\mwx_gameplay\aw_map_ui.txt.
    # AW-FINISH F3 (13 Dec/14 Dec): REMOVED - AW map streaks/events stay removed (user, 12 Dec) and
    # nothing in mwx shows these 21 rows. Claude approved the 21 (handoff\REPLY-A5-REVIEW.md) and then
    # the 44 `image,<name>` rows that Merge-Parts adds from this dump's streamed_images (every one ships
    # in its own AW map zone, handoff\REPLY-AW-FINISH-F3.md); all 65 are on
    # tools\zone\removals-approved.txt, so the build's vanished set must be exactly those 65.
    # Re-enable only if a map streak UI comes back (delete the two comment markers).
    $PARTS['mwx_gameplay'] += @{ part = 'aw_map_ui'; source = 'aw_map_assets'; filter = 'all'; include = '^$'
       extraFile = 'zone_source\mwx_gameplay\aw_map_ui.txt'
       note = 'the AW maps 2d UI materials (dpad killstreak icons, railgun HUD, reticles) + their images' }
# N35: the private-match map selection draws each map's thumbnail from an image named after the map
# (loadscreen_mp_<map>; the AW ports keep their s1_ name). Those images live in each usermap's
# <map>_load.ff, which is not a startup zone, so every usermap tab showed a checkerboard once
# hmw_nightshade stopped loading. One small zone with all of them, loaded FIRST so the map menu can
# resolve them (the stock MWR maps' previews are in the stock ui zones).
$PARTS['mwx_ui'] = @(
    @{ part = 'loadscreens'; source = 'mwx_ui'; stage = 'mwx_ui'; filter = 'all'
       note = 'map selection loadscreen images of the 38 usermaps (N35)'
       # R2/F10: our mode strings as `localize` assets (one asset per key, the source file is
       # zonetool\mwx_ui\localizedstrings\<KEY>). H1 resolves a compiled &"KEY" ref by finding a
       # localize asset named KEY in a loaded zone; mwx_ui is a startup zone, so no extra
       # fastfile is needed (the 9-zone limit, ZL-4). Keys: zone_source\mwx_ui\strings.txt.
       extraFile = 'zone_source\mwx_ui\strings.txt,zone_source\mwx_ui\vote.txt' }
    # PT-FIX-2 (8 Dec): the four AAR award materials mp/awardtable.csv names but no zone ships
    # (award_skull/hero/trophy/triumph); copies of the closest stock medal materials, listed as
    # substitutions in reports\PTFIX2.md (gen-award-icons.py).
    @{ part = 'award_icons'; source = 'mwx_award_icons'; filter = 'all'
       note = 'AAR award art HMW names but does not ship (stock medal substitutes)' }
    # PT-FIX-2 (8 Dec): HMW's patch_ui_mp replaced the zone that carried the stock MWR gametype
    # icons, so mp/gametypestable.csv's image column pointed at materials no loaded zone had (the
    # private-match mode rows drew the default). Dumped from techsets_ui_mp; the images they name
    # (h1_game_mode_*) are in ui_mp, which loads. `dz`/`infect` already resolve.
    @{ part = 'gametype_icons'; source = 'mwx_gametype_icons'; filter = 'all'
       note = 'stock MWR gametype icon materials (h1_ui_icon_gamemode_*)' }
    # PT-FIX round 2 (10 Dec): HMW's rebuilt patch zones drop stock menu art, so the personalisation
    # screen asked for 300 char_h1_camo_*_col images and the depot cards asked for 41 materials that
    # no loaded zone had (mwx-logs\missing-assets.log). The stock patch_common_mp/patch_ui_mp still
    # have them: tools\zone\stage-stock-menu.ps1 dumps the list into work\stage\stock_menu. Adding only.
    @{ part = 'stock_menu'; source = 'stock_menu'; stage = 'stock_menu'; filter = 'all'
       note = 'char camo images + depot card materials from the stock patch zones (HMW drops them)' }
    # X19 tail (PARALLEL-1 P1): the Atlas/Sentinel rows factions.cpp appends to mp/factiontable.csv
    # copied HMW's delta/gign emblem and head icon, so the score box and the AAR showed HMW's art
    # (reports\AW-LAST-A6). AW's own 128px emblems (faction_128_atlas/_sentinel, material + image)
    # are in AW's ui_mp; the material comes on AW's `2d_s1`, which stage-aw-factions.py rewrites to
    # H1's `2d` (AW-FIX-2-2). Adding only. The AW stings need no rows: at_/se_spawn_music and
    # at_/se_victory_music already ship in the loaded H1 common_mp (audio in soundfile46.pak).
    @{ part = 'aw_factions'; source = 'aw_factions'; stage = 'aw_factions'; filter = 'all'
       note = 'AW faction emblems (faction_128_atlas/_sentinel, 2d materials + images) for the atlas/sentinel rows' }
)

# QUEUE-19 part 3: attachment-name fixes applied to the copied source after Copy-Source, per part
# (see Edit-PartSource). Key: zone -> part -> @{ <def name> = <attachkits.csv name> }.
$ATTACH_RENAMES = @{
    hmw_weapons = @{
        hmw_dlc = @{ 'iw5heartbeat' = 'heartbeat' }
    }
}

# QUEUE-19 part 4b: the MAC-10 lobby (patch) camo material uses the reflection techset
# m_l_sm_lmpb_dc1dn1ds1dg1dna1_r0c0n0sd0sr0om0_nfwpf + the reflectionRa constant, which renders
# as a mirror in the CAC preview. Copy it into our zone with the XM-LAR's camo techset
# (m_l_sm_lmpb_dc1dn1ds1dg1dna1_r0c0n0sd0om0_nfwpf, no reflectionRa). Key: zone -> part ->
# material -> @{ techset = ...; drop_constants = @(...) }.
$SENTRY_RED_FIXES = @{}
foreach ($piece in @('ammo_base', 'ammo_decal_base', 'barrel_base', 'feeder_base', 'main_base', 'stand_base'))
{
    $SENTRY_RED_FIXES["m/mtl_h2_mg_sentry_minigun_${piece}_obj_red"] = @{
        techset = 'm_l_sm_a0c0_cltrans_objective_h2'
        drop_constants = @('envMapParms')
        state_from = 'mc/mtl_weapon_remote_turret_iw5_obj_red'
    }
}
$MATERIAL_FIXES = @{
    hmw_weapons = @{
        # CF4 (18 Dec): an lmpb material without the env-BRDF slot reads past its texture table when
        # drawn (same class as CLEAN-FIX-1 F3, mp_crosswalk_ss).
        nightshade_rest = @{
            'm/mtl_weapon_l115a3_rangefinder_alpha' = @{ add_envbrdf = $true }
        }
        mwr_fixes = @{
            'm/mtl_wpn_h1_smg_mac10_patch_camo' = @{
                techset = 'm_l_sm_lmpb_dc1dn1ds1dg1dna1_r0c0n0sd0om0_nfwpf'
                drop_constants = @('reflectionRa')
            }
        }
        # N36: the crossbow's camo-ready material came from AW with AW's technique set
        # (..._sd0sr0om0_nfwpf_ctq_s1 + reflectionRa); the H1 camo blend is the XM-LAR/MAC-10
        # camo techset, so the engine did not swap the camo images into it (the CAC preview and
        # a match stayed plain). Same fix as the MAC-10.
        aw_crossbow = @{
            'm/mtl_crossbow_camo' = @{
                techset = 'm_l_sm_lmpb_dc1dn1ds1dg1dna1_r0c0n0sd0om0_nfwpf'
                drop_constants = @('reflectionRa')
            }
            # CF3-D2 (18 Dec): scope body and lens kept AW's technique sets: body flat grey, lens black.
            # Same as H1's own optics now.
            'm/mtl_crossbow_scope_base' = @{
                techset = 'm_l_sm_lmpb_r0c0n0sd0om0_nfwpf'
                drop_constants = @('reflectionRa')
                state_from = 'm/mtl_attach_h1_acog_base'
            }
            'm/mtl_crossbow_glass_base' = @{
                techset = 'm_l_sm_lmpb_ndw_b0c0n0sd0_cltrans'
                drop_constants = @('reflectionRa')
                state_from = 'm/mtl_attach_h1_optic_red_dot_glass'
            }
            # CP1-CROSSBOW-2 (21 Dec): P4, the light/white rim around the built-in sight. The rim
            # (surface 19 of vm_crossbow_base: the outer ring and its four brackets) is AW's
            # m/mtl_iron_sights_color - an "nc" (vertex-colour, no colour map) iron-sight material,
            # so it drew the mid-grey wep_shared_gray_swatch colour while the sight body is near
            # black. That material is shared (H1's common zone, HMW's MP40/MORS), so the crossbow
            # gets its own copy that uses the scope body's material, techset and state: the ring
            # then samples the body's own texture (dark metal, gold tabs), i.e. looks like the rest
            # of the sight as in AW. The model rename + the material copy are made by the ring step
            # in the -Transients block below (before the transient scan), same-length string as the
            # camo one.
            'm/mtl_crossbow_ring_col' = @{
                techset = 'm_l_sm_lmpb_r0c0n0sd0om0_nfwpf'
                drop_constants = @('reflectionRa')
                state_from = 'm/mtl_attach_h1_acog_base'
            }
        }
    }
    # AW-FIX-2-2 (11 Dec): the AW maps' 2d UI materials (part aw_map_ui) came from the maps' zones on
    # `2d_s1`, which is H1's `2d` under another name and a techset the AW usermaps ship themselves -
    # mwx_gameplay loads first, so our copy won, and its `unlit_2d_s1` technique was never staged: the
    # built zone had a 2d_s1 with a null technique and every AW map crashed at match start
    # (0x1406DC397, handoff\BLOCKED-AW-FIX-2-2.md). stage-aw-map-assets.py writes the staged material
    # JSONs with `2d` and stages no 2d_s1, but Copy-Source keeps an existing material JSON (Q20 2g),
    # so a rebuilt zone would keep the old name; this redoes the swap on every rebuild.
    mwx_gameplay = @{
        # CF4 (18 Dec): the sentry's red "cannot place here" materials name a techset that wants a
        # specular map they do not have; the renderer then reads past their texture table and crashes
        # (0x1406B33F4, any map, whenever a sentry is held at a bad spot). Their green twins and the red
        # remote turret use the colour-only techset: same here, with the red turret's state/colour data.
        # tools\test\material-check.py finds this class on a running client.
        killstreaks_base = $SENTRY_RED_FIXES
        aw_map_ui = @{
            'charged_shot_reticle' = @{ techset = '2d' }
            'dpad_killstreak_blackbox' = @{ techset = '2d' }
            'dpad_killstreak_blackbox_inactive' = @{ techset = '2d' }
            'dpad_killstreak_blackbox_static' = @{ techset = '2d' }
            'dpad_killstreak_dam' = @{ techset = '2d' }
            'dpad_killstreak_dam_inactive' = @{ techset = '2d' }
            'dpad_killstreak_dam_static' = @{ techset = '2d' }
            's1_railgun_hud_inner_frame_edge' = @{ techset = '2d' }
            's1_railgun_hud_inner_frame_edge_right' = @{ techset = '2d' }
            's1_railgun_hud_reticle_center' = @{ techset = '2d' }
            's1_railgun_hud_reticle_meter_circ' = @{ techset = '2d' }
        }
    }
}

# QUEUE-19 part 4c: whole-string fixes in a part's weapon defs (the Sarsaparilla def names the
# bottle's model; the stock jun6 zones carry a distinct broken_bottle_2 model). Empty until the
# model's material/image closure is dumped from the stock patch_common_mp (CHECKPOINT-Q19-4c2).
# Key: zone -> part -> weapon ref -> @{ <old string> = <new string> }.
# QUEUE-19 part 9 icons: DISABLED until x64zt parses the icon PNGs (gfx_image::init logs
# "Image ... not found" and stores a 1x1 red placeholder; CHECKPOINT-Q19-9d). The def edit would
# be:
#   'iw5_exocrossbow_mp' = @{
#       'hudIcon": "hud_icon_exocrossbow' = 'hudIcon": "wpn_iw5_exocrossbow_icon_cac'
#       'killIcon": "hud_icon_exocrossbow' = 'killIcon": "wpn_iw5_exocrossbow_icon_hud'
#       'ammoCounterIcon": "hud_icon_exocrossbow' = 'ammoCounterIcon": "wpn_iw5_exocrossbow_icon_hud'
#       'dpadIcon": "hud_icon_exocrossbow' = 'dpadIcon": "wpn_iw5_exocrossbow_icon_hud'
#   }
# QUEUE-19 part 4c: the Sarsaparilla def names the bottle's model; point it at the stock _2 model.
# QUEUE-19 part 9 icons: the crossbow def points its icons at the rendered CAC/HUD materials
# (tools\weapon-icons\make-icons.ps1). hudIcon is the CAC row + header icon (the crossbow's statstable
# col 6 in stock_weapons_data.hpp does the same for the row), killIcon/dpadIcon the HUD ones.
# ammoCounterIcon stays the def's original `hud_icon_exocrossbow`: it selects the ammo-counter *style*,
# and the rendered HUD icon made the counter print its raw value ("1.240625", REPLY-Q19-shots2 C).
# 7 Dec: CAC icon images replaced by the MWR-style renders of tools\weapon-icons\render-hmw-icons.ps1
# (TGA in $IconDir, named like the image). Key: zone -> image names. Only the MW3-sourced icons that
# our zones carry; the h2m_weapon_* icons live in HMW's own patch zone.
$IconDir = 'F:\hmw-workspace\work\icons'
$ICON_IMAGES = @{
    # 7 Dec (QUEUE-21 part 4): only HMW's own image name stays ours. The other 12 names
    # (weapon_mp7, weapon_msr, weapon_pm9, weapon_as50, weapon_g36c, weapon_ksg, d25s,
    # pkp_pecheneg, weapon_l118a, weapon_iw5acr, weapon_usr, weapon_aac1) are ALSO the CAC icon
    # cells of the stock MWR guns of the same name, and the user/Claude decision is that those keep
    # the stock MWR art - replacing the image file would change both. The HMW guns of those names
    # keep HMW's art as well (a same-name override does not replace HMW's assets anyway).
    mwx_weapons = @('h2m_weapon_fmg9')
}
$DEF_RENAMES = @{
    hmw_weapons = @{
        # 6 Dec: the defs' placeholder bodies -> the furniture kit's real base models
        # (mp/furniturekits/base.csv "base" rows; stage-stock-models.ps1 stages them)
        mwr_dlc = @{
            'h1_aprsmg_mp' = @{
                'wpn_h1_smg_vz61_vm_camo' = 'wpn_h1_smg_fang45_vm_camo'
                'wpn_h1_smg_vz61_npc_camo' = 'wpn_h1_smg_fang45_npc_camo'
            }
            'h1_junsnp_mp' = @{
                'wpn_h1_sni_m40a3_vm_camo' = 'wpn_h1_sni_tac330_vm_camo'
                'wpn_h1_sni_m40a3_npc_camo' = 'wpn_h1_sni_tac330_npc_camo'
            }
        }
        mwr_melee = @{
            'h1_meleejun6_mp' = @{
                'wpn_h1_melee_broken_bottle_vm' = 'wpn_h1_melee_broken_bottle_2_vm'
                'wpn_h1_melee_broken_bottle_npc' = 'wpn_h1_melee_broken_bottle_2_npc'
            }
        }
        aw_crossbow = @{
            'iw5_exocrossbow_mp' = @{
                'hudIcon": "hud_icon_exocrossbow' = 'hudIcon": "wpn_iw5_exocrossbow_icon_cac'
                'killIcon": "hud_icon_exocrossbow' = 'killIcon": "wpn_iw5_exocrossbow_icon_hud'
                'dpadIcon": "hud_icon_exocrossbow' = 'dpadIcon": "wpn_iw5_exocrossbow_icon_hud'
                # revert the counter style the 13:48 build renamed (the zone source keeps it, so this
                # is a no-op on a fresh dump and an undo on an already-renamed source)
                'ammoCounterIcon": "wpn_iw5_exocrossbow_icon_hud' = 'ammoCounterIcon": "hud_icon_exocrossbow'
                # N29: the AW def has empty ammo/clip names; the HUD counter then prints a bogus
                # `UI_MP/SCRIPTMENUS/.MENU` path instead of the ammo text. Use the crossbow's own
                # localized name (it resolves, the CAC shows CROSSBOW).
                'szAmmoName": "' = 'szAmmoName": "WEAPON_EXPLOSIVE_EXO_CROSSBOW'
                'szClipName": "' = 'szClipName": "WEAPON_EXPLOSIVE_EXO_CROSSBOW'
            }
        }
    }
}

# 6 Dec: attachments appended to a def's `attachments` list (the CAC offers a kit only when the def
# lists all of its attachments - Engine.DoesWeaponSupportAttachment). Stock MWR gave several DLC guns
# very short lists (Prokolot: silencer only, BR9: none). Rule for adding one:
#   - a model attachment (optic, silencer, launcher) only when the gun's view model has the
#     attachment model's root tag (hmw-workbench -fit-report -weapon <def>, or the xmb's tag_ strings
#     for the stock models): Fang 45 has tag_reflex/acog/silencer, TAC-330 tag_acog/thermal_scope,
#     BR9 tag_silencer, BOS14 every optic tag, Lynx/PSD9/MK8 tag_reflex
#   - the stat-only MWR attachments (gripmwr, xmagmwr, longbarrelmwr, heartbeatmwr: no model) where
#     the kit's weapon classes allow them (attach_kits.cpp)
# Key: zone -> part -> def -> @(attachment names).
$DEF_ATTACH_ADD = @{
    hmw_weapons = @{
        mwr_dlc = @{
            'h1_aprsmg_mp' = @('reflexvarmwr', 'gripmwr', 'xmagmwr', 'longbarrelmwr')
            # ATTACH-FIT-1 (22 Dec): the approved MWR adds/removes (tasks\ATTACH-PROPOSAL.md after
            # "User decisions"): the masterkey on the AUG rifle (fits 1P+3P, sheet mwr-ast.png), and
            # the grip leaves both MWR rifles (decision 1: grip stays on the SMGs, not the rifles).
            'h1_aprast_mp' = @('holosightmwr', 'reflexvarmwr', 'thermalmwr', 'masterkeymwr', 'masterkeypremwr', 'xmagmwr', 'longbarrelmwr', 'heartbeatmwr')
            'h1_augast_mp' = @('reflexvarmwr', 'xmagmwr', 'longbarrelmwr', 'heartbeatmwr')
            'h1_augsmg_mp' = @('reflexvarmwr', 'gripmwr')
            'h1_junlmg_mp' = @('reflexvarmwr', 'xmagmwr', 'longbarrelmwr')
            'h1_junsnp_mp' = @('thermalmwr')
            'h1_aprpst_mp' = @('xmagmwr', 'longbarrelmwr')
            # P31 (22 Dec): silencermwr dropped - the def already lists it (statstable), so the list
            # gave the AUG-pistol the kit twice.
            'h1_augpst_mp' = @('xmagmwr', 'longbarrelmwr')
        }
    }
}

# 6 Dec: Z3 renamed the weapon zone to mwx_weapons ($PARTS['mwx_weapons'] = the hmw_weapons parts),
# but these fix tables stayed keyed by 'hmw_weapons' - so since Z3 none of them reached the deployed
# zone (crossbow icons + ammo name -> the HUD printed UI_MP/SCRIPTMENUS/.MENU, the heartbeat kit hid
# on the HMW DLC guns, the MAC-10 mirror camo, the Sarsaparilla model). Same parts, same fixes.
# CF3-D2 (18 Dec): height of tag_ads in the crossbow's ADS animations, zone -> xanim -> the z minimum
# and z step of its quantised translation track (floats at `offset` and `offset + 12`). The built-in
# scope's pair had been raised by 0.72 (a Nov experiment), which put the scope above the screen centre;
# the red dot's pair was never raised when the sight moved down onto the rail on 7 Dec.
$ANIM_HEIGHTS = @{
    mwx_weapons = @{
        vm_crossbow_ads_up          = @{ offset = 0x131; min = 0.0 }
        vm_crossbow_ads_down        = @{ offset = 0x134; min = -0.077 }
        vm_crossbow_reddot_ads_up   = @{ offset = 0x137; step = 0.004914 }
        vm_crossbow_reddot_ads_down = @{ offset = 0x13a; step = 0.004867 }
    }
}

# CP1-CROSSBOW-2 (21 Dec): P22, the built-in sight under a fitted optic. The sight's geometry (the
# ring, lens, target plate and its reticle arcs) is rigid to tag_sight_front_on on the view model
# and on the world model (fit-crossbow-tags.ps1), so an optic that hides that tag removes the whole
# sight. HMW's own reflex/acog do the same to H1's guns. The crossbow's kits (acogcrossbow,
# reflexcrossbow) shipped with empty hideTags.
# Key: zone -> part -> attachment name -> @(tags to hide).
$ATTACH_HIDE_TAGS = @{
    mwx_weapons = @{
        aw_crossbow = @{
            'acogcrossbow'   = @('tag_sight_front_on')
            'reflexcrossbow' = @('tag_sight_front_on')
        }
    }
}

foreach ($table in @($ATTACH_RENAMES, $MATERIAL_FIXES, $DEF_RENAMES, $DEF_ATTACH_ADD, $ATTACH_HIDE_TAGS))
{
    if ($table.ContainsKey('hmw_weapons') -and -not $table.ContainsKey('mwx_weapons')) { $table['mwx_weapons'] = $table['hmw_weapons'] }
}

function Get-GameDir
{
    param([string]$Explicit)
    if ($Explicit) { return (Resolve-Path $Explicit).Path }
    if ($env:HMW_GAME_DIR) { return $env:HMW_GAME_DIR }
    $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    # the workspace is a sibling of the repo (F:\hmw-client, F:\hmw-workspace)
    $candidates = @(
        (Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'),
        'F:\hmw-workspace\paths.json'
    )
    foreach ($paths in $candidates)
    {
        if (Test-Path $paths)
        {
            $doc = Get-Content $paths -Raw | ConvertFrom-Json
            if ($doc.games.mwr_hmw) { return $doc.games.mwr_hmw }
        }
    }
    throw 'game folder not found: pass -GameDir, set HMW_GAME_DIR or paths.json'
}

$game = Get-GameDir $GameDir
$tool = Join-Path $game 'x64zt.exe'
# CLEAN-1 step 4: the dumps live in the workspace (paths.json zones.dump), not in the game folder.
# N35: build sources that are not dumps (the staged map loadscreens) live in paths.json zones.stage.
# The list of images and their source zones is tools\zone\loadscreens.txt; stage-loadscreens.ps1
# (re)creates the stage folder from the dumps (Q20: loadscreen_mp_plaza2ab for Arkaden, which exists
# only in hmw_nightshade - the stock MWR preview is loadscreen_mp_plaza2).
$dumpRoot = Join-Path $game 'dump'
$stageRoot = Join-Path $game 'stage'
foreach ($paths in @((Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'hmw-workspace\paths.json'), 'F:\hmw-workspace\paths.json'))
{
    if (Test-Path $paths)
    {
        $doc = Get-Content $paths -Raw | ConvertFrom-Json
        if ($doc.zones -and $doc.zones.dump) { $dumpRoot = $doc.zones.dump }
        if ($doc.zones -and $doc.zones.stage) { $stageRoot = $doc.zones.stage }
        break
    }
}
$sourceRoot = Join-Path $game 'zone_source'
$zonetoolRoot = Join-Path $game 'zonetool'
$zoneDir = Join-Path $game 'mwx\zone'
$hmwZoneDir = Join-Path $game 'hmw-mod\zone'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$archive = 'F:\archive'
$pathsFile = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'hmw-workspace\paths.json'
if (Test-Path $pathsFile)
{
    $doc = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if ($doc.archive) { $archive = $doc.archive }
}

if (-not (Test-Path $tool)) { throw "missing $tool" }

function Say([string]$text) { Write-Host ("[repack] " + $text) }

# --- Z4: transient gun models ---------------------------------------------------------------
# tools\zone\transients.csv lists the guns whose view/world models move out of the startup zones
# into per-gun transient zones. transients.py builds those zones, the engine list
# transient\common_core_mp.asslist and a manifest (the startup rows to drop, the defs to flag).
# The engine maps an asset hash to the file that provides it (CL_TransientMem_RegisterFile), so a
# model listed in a transient must not be built in a startup zone as well.
$TransientExclude = @{}
$TransientDefs = @()
$TransientMaterials = @{}
$transientStage = Join-Path $zonetoolRoot 'transients\common_core_mp.asslist'
if ($Transients)
{
    # N36 (5 Dec): the crossbow's camo material. H1 applies a weapon camo to the model materials
    # whose name ends in "_camo" (every HMW/MWR gun's body surfaces use mtl_*_camo, and that is
    # what makes the CAC preview and a match show the pattern). The AW crossbow's model names its
    # camo-ready material m/mtl_crossbow_base (AW pointed at it with the weapon def's
    # camoWorldModelMaterialOverride, a field H1's weapon asset does not have), so it always drew
    # plain. Rename the reference in the two model files to a same-length "_camo" name (the .xmb
    # stores the material name inline, so the byte length must not change) and add the two
    # material assets (copies of the base, which already carries the camo overlay images) to the
    # dump; transients.py then keeps them resident and the model uses them. Idempotent.
    $crossbowDump = Join-Path $dumpRoot 'hmw_aw_weapons'
    $crossbowModels = @('vm_crossbow_base', 'npc_crossbow_base')
    $enc = [Text.Encoding]::GetEncoding(28591)  # latin1: byte-for-byte
    $renamed = 0
    foreach ($m in $crossbowModels)
    {
        $file = Join-Path (Join-Path $crossbowDump 'xmodel') ($m + '.xmb')
        if (-not (Test-Path $file)) { throw "crossbow camo: model $file missing" }
        $text = $enc.GetString([IO.File]::ReadAllBytes($file))
        if ($text.Contains('mtl_crossbow_camo')) { continue }
        if (-not $text.Contains('mtl_crossbow_base')) { throw "crossbow camo: no base material string in $file" }
        $new = $text.Replace('ms/mtl_crossbow_base', 'ms/mtl_crossbow_camo').Replace('m/mtl_crossbow_base', 'm/mtl_crossbow_camo')
        if ($new.Length -ne $text.Length) { throw "crossbow camo: rename changed the length of $file" }
        if (-not $DryRun) { [IO.File]::WriteAllBytes($file, $enc.GetBytes($new)) }
        $renamed++
    }
    foreach ($sub in @('m', 'ms'))
    {
        $oldName = "$sub/mtl_crossbow_base"
        $newName = "$sub/mtl_crossbow_camo"
        $src = Join-Path (Join-Path (Join-Path $crossbowDump 'materials') $sub) 'mtl_crossbow_base.json'
        $dst = Join-Path (Join-Path (Join-Path $crossbowDump 'materials') $sub) 'mtl_crossbow_camo.json'
        if (-not (Test-Path $src)) { throw "crossbow camo: material $src missing" }
        if (-not (Test-Path $dst))
        {
            if (-not $DryRun)
            {
                $json = [IO.File]::ReadAllText($src).Replace('"name": "' + $oldName + '"', '"name": "' + $newName + '"')
                [IO.File]::WriteAllText($dst, $json, (New-Object System.Text.UTF8Encoding($false)))
            }
            Say ("crossbow camo: material {0} added" -f $newName)
        }
    }
    if ($renamed -gt 0) { Say ("crossbow camo: {0} model file(s) now name mtl_crossbow_camo" -f $renamed) }

    # CP1-CROSSBOW-2 (21 Dec): P4, the light rim around the built-in sight. The rim is its own
    # surface (19 of vm_crossbow_base) on AW's m/mtl_iron_sights_color, an "nc" iron-sight material
    # without a colour map, so it drew the mid-grey swatch colour next to the near-black sight body.
    # That material is shared (H1 common, HMW's MP40/MORS), so the crossbow gets its own copy of the
    # scope body's material under a same-length name (the .xmb stores the name inline, so the byte
    # length must not change - same rule as the camo rename above) and the view model points at it;
    # $MATERIAL_FIXES then gives it the body's techset/state. It must exist before transients.py
    # scans the model, which is why this sits inside the -Transients block. Idempotent.
    $ringOld = 'm/mtl_iron_sights_color'
    $ringNew = 'm/mtl_crossbow_ring_col'
    if ($ringOld.Length -ne $ringNew.Length) { throw "crossbow ring: material name length differs" }
    $ringModels = 0
    foreach ($m in $crossbowModels)
    {
        $file = Join-Path (Join-Path $crossbowDump 'xmodel') ($m + '.xmb')
        if (-not (Test-Path $file)) { continue }
        $text = $enc.GetString([IO.File]::ReadAllBytes($file))
        if (-not $text.Contains($ringOld)) { continue }
        $new = $text.Replace($ringOld, $ringNew)
        if ($new.Length -ne $text.Length) { throw "crossbow ring: rename changed the length of $file" }
        if (-not $DryRun) { [IO.File]::WriteAllBytes($file, $enc.GetBytes($new)) }
        $ringModels++
    }
    $ringDir = Join-Path (Join-Path $crossbowDump 'materials') 'm'
    $ringSrc = Join-Path $ringDir 'mtl_crossbow_scope_base.json'
    $ringDst = Join-Path $ringDir 'mtl_crossbow_ring_col.json'
    if (-not (Test-Path $ringSrc)) { throw "crossbow ring: material $ringSrc missing" }
    if (-not (Test-Path $ringDst))
    {
        if (-not $DryRun)
        {
            $json = [IO.File]::ReadAllText($ringSrc).Replace('"name": "m/mtl_crossbow_scope_base"',
                '"name": "' + $ringNew + '"')
            [IO.File]::WriteAllText($ringDst, $json, (New-Object System.Text.UTF8Encoding($false)))
        }
        Say ("crossbow ring: material {0} added" -f $ringNew)
    }
    if ($ringModels -gt 0) { Say ("crossbow ring: {0} model file(s) now name {1}" -f $ringModels, $ringNew) }

    $python = @()
    if ($env:PYTHON) { $python = @($env:PYTHON) }
    else
    {
        $py = Get-Command py -ErrorAction SilentlyContinue
        if ($py) { $python = @($py.Source, '-3') } else { $python = @('python') }
    }
    $pyArgs = @((Join-Path $PSScriptRoot 'transients.py'),
        '--list', (Join-Path $PSScriptRoot 'transients.csv'),
        '--game', $game, '--dump', $dumpRoot, '--list-out', $transientStage,
        '--manifest', (Join-Path $zonetoolRoot 'transients.manifest.json'))
    if ($DryRun) { $pyArgs += '--dry-run' }
    Say ("transients: " + ($python -join ' ') + " " + ($pyArgs -join ' '))
    & $python[0] @($python | Select-Object -Skip 1) @pyArgs
    if ($LASTEXITCODE -ne 0) { throw "transients.py failed ($LASTEXITCODE)" }
}
# CL (7 Dec): a repack without -Transients used to drop the transient state: mwx_gameplay lost
# the engine list (no gun model streamed - placeholder slabs on other players, no view models) and
# the startup zones got the moved models back. Every repack now reuses the last transient build
# (list + manifest); -Transients only rebuilds them. Without them there is nothing to reuse.
$transientManifest = Join-Path $zonetoolRoot 'transients.manifest.json'
$UseTransients = [bool]$Transients
if (-not $Transients -and (Test-Path $transientStage) -and (Test-Path $transientManifest))
{
    $UseTransients = $true
    Say "transients: reusing the last transient build (list + manifest); -Transients rebuilds them"
}
elseif (-not $Transients -and (Test-Path (Join-Path $PSScriptRoot 'transients.csv')))
{
    throw "transients: no previous transient build ($transientStage / $transientManifest); run with -Transients"
}
if ($UseTransients)
{
    if (-not $DryRun)
    {
        $manifest = Get-Content (Join-Path $zonetoolRoot 'transients.manifest.json') -Raw | ConvertFrom-Json
        foreach ($row in $manifest.exclude) { $TransientExclude[($row[0] + ',' + $row[1])] = $true }
        foreach ($prop in $manifest.defs.PSObject.Properties) { $TransientDefs += @($prop.Value) }
        $TransientDefs = @($TransientDefs | Sort-Object -Unique)
        if ($manifest.materials)
        {
            foreach ($prop in $manifest.materials.PSObject.Properties) { $TransientMaterials[$prop.Name] = @($prop.Value) }
        }
        Say ("transients: {0} startup rows excluded, {1} defs flagged, {2} material set(s)" -f $TransientExclude.Count, $TransientDefs.Count, $TransientMaterials.Count)
    }
    # the list is a rawfile of our earliest zone; its row belongs in that zone's CSV
    $PARTS['mwx_gameplay'] = @($PARTS['mwx_gameplay']) + @(
        @{ part = 'transient_list'; source = 'hmw_killstreak'; filter = 'all'; include = '^$'
           extra = @('rawfile,transient/common_core_mp.asslist')
           note = 'Z4: the engine transient list (built by tools\zone\transients.py -Transients)' }
    )
}

# S2 (OC-FACTIONS, 25 Dec): the port armies' bodies, heads and hands as character transients. One
# small file per model (mp_shirt_<n>_tr / mp_head_<n>_tr / mp_viewarm_<n>_tr, our own numbers no
# stock file uses), merged into the same engine list as the gun pools; `factions-exclude.tsv` drops
# the resident copies from mwx_factions (the materials and their images stay, they are the art the
# map's two armies use). The file list is tools\zone\factions-transients.csv, generated from
# src\client\component\armies_port_data.hpp by `factions-transients.py --write-list`.
# Order matters: -Transients writes the gun list first, this script merges the character pools in.
$factionsExclude = Join-Path $PSScriptRoot 'factions-exclude.tsv'
if ($FactionsTransients)
{
    $py = Get-Command py -ErrorAction SilentlyContinue
    if ($env:PYTHON) { $python = @($env:PYTHON) }
    elseif ($py) { $python = @($py.Source, '-3') }
    else { $python = @('python') }
    $pyArgs = @((Join-Path $PSScriptRoot 'factions-transients.py'), '--build',
        '--dump', $zonetoolRoot, '--scratch', $game, '--out', (Join-Path $game 'mwx\zone'),
        '--list-out', $transientStage, '--manifest', $factionsExclude)
    if ($FactionsArmies) { $pyArgs += @('--armies', $FactionsArmies) }
    if ($DryRun) { $pyArgs += '--dry-run' }
    Say ("factions transients: " + ($python -join ' ') + " " + ($pyArgs -join ' '))
    & $python[0] @($python | Select-Object -Skip 1) @pyArgs
    if ($LASTEXITCODE -ne 0) { throw "factions-transients.py failed ($LASTEXITCODE)" }
    # the list must reach the zone even when -Transients did not run in this invocation
    if (-not $UseTransients)
    {
        $PARTS['mwx_gameplay'] = @($PARTS['mwx_gameplay']) + @(
            @{ part = 'transient_list'; source = 'hmw_killstreak'; filter = 'all'; include = '^$'
               extra = @('rawfile,transient/common_core_mp.asslist')
               note = 'S2: the engine transient list (guns + the port armies)' }
        )
        $UseTransients = $true
    }
    if ((Test-Path $factionsExclude) -and -not $DryRun)
    {
        foreach ($line in [IO.File]::ReadAllLines($factionsExclude))
        {
            $line = $line.Trim()
            if (-not $line -or $line.StartsWith('#')) { continue }
            $TransientExclude[$line] = $true
        }
        Say ("factions transients: {0} mwx_factions row(s) excluded" -f $TransientExclude.Count)
    }
}

function Install-TransientList
{
    # the list lives in our earliest zone; copy the generated file into its source tree (after
    # Copy-Source, which -Clean can wipe)
    $dst = Join-Path (Join-Path $zonetoolRoot 'mwx_gameplay\transient') 'common_core_mp.asslist'
    if (-not (Test-Path $transientStage)) { throw "transient list $transientStage missing" }
    if ($DryRun) { Say "would copy $transientStage -> $dst"; return }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item $transientStage $dst -Force
    Say ("transient list -> {0} ({1} bytes)" -f $dst, (Get-Item $dst).Length)
}

function Set-LeafDedup([string[]]$zoneNames)
{
    # Z3c (Z4 step 3): an image/xanim that several of these zones build lives in the EARLIEST one;
    # the later zones keep a reference row (`type,,name`). Only leaves - a sound or a model can have
    # a dependency closure, which a cross-zone move would split (BLOCKED-Z3-1).
    $types = @('image', 'xanim')
    $order = @{}
    for ($i = 0; $i -lt $zoneNames.Count; $i++) { $order[$zoneNames[$i]] = $i }
    $owner = @{}
    foreach ($z in $zoneNames)
    {
        foreach ($line in [IO.File]::ReadAllLines((Join-Path $sourceRoot "$z.csv")))
        {
            if (-not $line -or $line.StartsWith('//')) { continue }
            $p = $line.Split(',')
            if ($p.Length -lt 2 -or $types -notcontains $p[0] -or $p[1] -eq '') { continue }
            $key = $p[0] + ',' + $p[1]
            if (-not $owner.ContainsKey($key) -or $order[$z] -lt $order[$owner[$key]]) { $owner[$key] = $z }
        }
    }
    $total = 0
    foreach ($z in $zoneNames)
    {
        $csv = Join-Path $sourceRoot "$z.csv"
        $lines = [IO.File]::ReadAllLines($csv)
        $out = New-Object System.Collections.Generic.List[string]
        $moved = 0
        foreach ($line in $lines)
        {
            if (-not $line -or $line.StartsWith('//')) { $out.Add($line); continue }
            $p = $line.Split(',')
            if ($p.Length -ge 2 -and $types -contains $p[0] -and $p[1] -ne '' -and
                $owner.ContainsKey(($p[0] + ',' + $p[1])) -and $owner[($p[0] + ',' + $p[1])] -ne $z)
            {
                $out.Add($p[0] + ',,' + $p[1])
                $moved++
                continue
            }
            $out.Add($line)
        }
        if ($moved -gt 0)
        {
            if (-not $DryRun) { [IO.File]::WriteAllLines($csv, $out) }
            Say ("dedup leaves {0}: {1} built row(s) become references to an earlier zone" -f $z, $moved)
            $total += $moved
        }
    }
    Say ("dedup leaves: {0} row(s) deduplicated over {1} zones" -f $total, $zoneNames.Count)
}

function Add-TransientMaterials([string]$zoneName)
{
    # a transient zone references its materials (`material,,<name>`), so they stay resident in the
    # startup zone that carries the def (x64zt built them as model dependencies before Z4)
    if ($TransientMaterials.Count -eq 0) { return }
    $csv = Join-Path $sourceRoot "$zoneName.csv"
    $lines = [IO.File]::ReadAllLines($csv)
    $have = @{}
    $defs = @{}
    foreach ($line in $lines)
    {
        $p = $line.Split(',')
        if ($p.Length -lt 2) { continue }
        if ($p[0] -eq 'material') { $have[$p[1].TrimStart(',')] = $true }
        elseif ($p[0] -eq 'weapon') { $defs[$p[1]] = $true }
    }
    $add = New-Object System.Collections.Generic.List[string]
    foreach ($def in $defs.Keys)
    {
        if (-not $TransientMaterials.ContainsKey($def)) { continue }
        foreach ($m in $TransientMaterials[$def])
        {
            if ($have.ContainsKey($m)) { continue }
            $have[$m] = $true
            $add.Add("material,$m")
        }
    }
    if ($add.Count -eq 0) { return }
    if ($DryRun) { Say ("would add {0} transient material row(s) ({1})" -f $add.Count, $zoneName); return }
    [IO.File]::WriteAllLines($csv, @($lines) + @($add))
    Say ("added {0} transient material row(s) ({1})" -f $add.Count, $zoneName)
}

function Read-ZoneCsv([string]$path)
{
    # "type,name" rows; comments (//) and blank lines ignored. A row "type,,name" is a REFERENCE:
    # zonetool writes it for an asset the source zone only references (no data in that zone). The
    # marker must survive - a referenced row is declared from a loaded zone, never built, and the
    # ZONE-5 duplicate check skips it (QUEUE-19 S1: dropping the marker built the Sarsaparilla's
    # stock materials as full assets).
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($line in Get-Content $path)
    {
        $line = $line.Trim()
        if (-not $line -or $line.StartsWith('//')) { continue }
        $parts = $line.Split(',')
        if ($parts.Count -lt 2) { continue }
        $ref = $parts.Count -ge 3 -and $parts[1] -eq ''
        $rows.Add([pscustomobject]@{ type = $parts[0]; name = $parts[$parts.Count - 1]; ref = $ref })
    }
    return $rows
}

# --- ZONE-5: an asset lives in exactly one loaded zone -------------------------------
# zonetool's dumpcsv marks a streamed image with a leading `~` and appends the content
# hash (`~weapon_acog_iw6_spc-rgb&weap~de073c2f`); the hash differs per build, so it is
# not part of the name. The type names differ between a dump directory and a dumpcsv.
$SCRIPT:typeAliases = @{
    'xmodelsurfs' = 'xsurface'; 'xmodelsurf' = 'xsurface'; 'xsurfaces' = 'xsurface'
    'streamedimage' = 'image'; 'streamed_image' = 'image'; 'streamed_images' = 'image'
    'images' = 'image'; 'materials' = 'material'; 'techsets' = 'techset'
    'weapons' = 'weapon'; 'attachments' = 'attachment'; 'effects' = 'fx'
    'localizedstrings' = 'localizedstring'; 'physpresets' = 'physpreset'
    'physcollmaps' = 'physcollmap'; 'xanims' = 'xanim'; 'anims' = 'xanim'
    'vertexdecls' = 'vertexdecl'; 'rawfiles' = 'rawfile'; 'sounds' = 'sound'
    'loaded_sounds' = 'sound'
}

function Get-AssetKey([string]$type, [string]$name)
{
    $t = $type.Trim().ToLower()
    if ($SCRIPT:typeAliases.ContainsKey($t)) { $t = $SCRIPT:typeAliases[$t] }
    $n = $name.Trim().ToLower()
    if ($n.StartsWith('~')) {
        $i = $n.LastIndexOf('~')
        if ($i -gt 0 -and $n.Substring($i + 1) -match '^[0-9a-f]+$') { $n = $n.Substring(0, $i) }
    }
    return "$t,$n"
}

function Get-ZoneAssetListPath([string]$zoneName)
{
    $refsDumps = 'F:\refs\dumps'
    $pathsFile2 = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'hmw-workspace\paths.json'
    if (Test-Path $pathsFile2)
    {
        $doc2 = Get-Content $pathsFile2 -Raw | ConvertFrom-Json
        if ($doc2.dumps.refs) { $refsDumps = $doc2.dumps.refs }
    }
    foreach ($candidate in @(
        (Join-Path $sourceRoot "$zoneName.csv"),
        (Join-Path $dumpRoot "$zoneName\$zoneName.csv"),
        (Join-Path $dumpRoot "$zoneName"),
        (Join-Path $refsDumps $zoneName),
        (Join-Path $zonetoolRoot $zoneName)))
    {
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}

function Get-DuplicateAllowList([string]$explicit)
{
    # ZCHECK-2: `type/name  # reason` lines, the file zone-check's `dups --allow` reads.
    # Default: the workspace copy next to the repo (paths.json layout).
    $path = $explicit
    if (-not $path)
    {
        $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        foreach ($candidate in @(
            (Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tools\zone\dup-allow.txt'),
            'F:\hmw-workspace\tools\zone\dup-allow.txt'))
        {
            if (Test-Path $candidate) { $path = $candidate; break }
        }
    }
    $allow = @{}
    if (-not $path -or -not (Test-Path $path)) { Say ("allowlist: none ({0})" -f $path); return $allow }
    foreach ($line in Get-Content $path)
    {
        $text = ($line -replace '#.*$', '').Trim()
        if (-not $text) { continue }
        $allow[$text] = $true
    }
    Say ("allowlist: {0} name(s) kept ({1})" -f $allow.Count, $path)
    return $allow
}

function Get-OtherZoneNames([string]$zoneName){
    # every (type,name) that any other zone of the startup list, or the mod zone, defines
    $patches = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'src\client\component\patches.cpp'
    $names = @{}
    if (-not (Test-Path $patches)) { Say ("duplicates: $patches missing - exclusion skipped"); return $names }
    $text = Get-Content $patches -Raw
    $m = [regex]::Match($text, 'std::vector<std::string>\s+zones\s*\{(.*?)\};', 'Singleline')
    if (-not $m.Success) { Say 'duplicates: startup list not found - exclusion skipped'; return $names }
    $startup = @([regex]::Matches($m.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    $startup += 'mod'
    # always loaded before ours (stock MWR + HMW patch zones): their assets are not ours
    # (not patch_common_mp / patch_ui_mp: fastfiles.cpp loads the hmw_ zones in their place)
    $startup += @('common_mp', 'ui_mp', 'code_post_gfx_mp', 'pre_gfx', 'post_gfx', 'hmw_patch_common_mp', 'hmw_patch_ui_mp')
    foreach ($z in $startup)
    {
        if ($z -eq $zoneName) { continue }
        $list = Get-ZoneAssetListPath $z
        if (-not $list) { Say ("duplicates: $z has no asset list (skipped)"); continue }
        if (Test-Path $list -PathType Leaf)
        {
            foreach ($r in Read-ZoneCsv $list) { $names[(Get-AssetKey $r.type $r.name)] = $z }
        }
        else
        {
            # a dump/source dir: <dir>\<asset type dir>\<name>.<ext>
            foreach ($typeDir in Get-ChildItem $list -Directory)
            {
                $t = $typeDir.Name -replace '\..*$', ''
                foreach ($f in Get-ChildItem $typeDir.FullName -Recurse -File)
                {
                    $rel = $f.FullName.Substring($typeDir.FullName.Length).TrimStart('\')
                    $names[(Get-AssetKey $t ($rel -replace '\.[^.]*$', ''))] = $z
                }
            }
        }
    }
    Say ("duplicates: {0} names from {1} other loaded zones" -f $names.Count, ($startup.Count - 1))
    return $names
}

function Invoke-ZoneTool([string[]]$arguments, [string]$logName)
{
    $log = Join-Path $env:TEMP "repack-$logName.log"
    if ($DryRun) { Say ("would run: x64zt " + ($arguments -join ' ')); return $true }
    $p = Start-Process -FilePath $tool -ArgumentList $arguments -WorkingDirectory $game -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    if (-not $p.WaitForExit(3600 * 1000))
    {
        try { $p.Kill() } catch {}
        throw ("x64zt $($arguments -join ' ') timed out (log $log)")
    }
    $text = (Get-Content $log -Tail 20 -ErrorAction SilentlyContinue) -join "`n"
    # zonetool's own exit code is not reliable (0/empty either way) and the build log carries
    # harmless "failed to load ..." warnings, so only a missing zone is fatal here; the callers
    # verify the expected output file as well
    if ($text -match 'could not be found')
    {
        throw ("x64zt $($arguments -join ' ') failed: " + ($text -replace "\s+", ' '))
    }
    return $true
}

function Get-SourceDir([string]$source)
{
    # QUEUE-19 part 4c: the AW dump script writes the transient weapon-zone dumps flat into
    # dump\weapon_models\ (<zone>.csv + shared xmodel/xsurface dirs) instead of dump\<zone>\.
    $flat = Join-Path $dumpRoot "weapon_models"
    if (Test-Path (Join-Path $flat ($source + '.csv'))) { return $flat }
    return (Join-Path $dumpRoot $source)
}

function Get-TransientSourceKey([string]$rel)
{
    # Z4: the (type,name) of a zone source file that belongs to a model asset, else $null
    $parts2 = $rel.Split('\')
    if ($parts2.Length -lt 2) { return $null }
    $name = [IO.Path]::GetFileNameWithoutExtension($parts2[-1])
    switch ($parts2[0].ToLowerInvariant())
    {
        'xmodel' { return "xmodel,$name" }
        'xsurface' { return "xmodelsurfs,$name" }
    }
    return $null
}

function Ensure-Dump([string]$source, [switch]$Force)
{
    $dir = Get-SourceDir $source
    $csv = Join-Path $dir "$source.csv"
    if ((Test-Path $csv) -and -not $Force)
    {
        Say ("dump ${source}: present ({0} rows)" -f (Read-ZoneCsv $csv).Count)
        return $csv
    }
    if ($Force -and (Test-Path $dir))
    {
        $old = Join-Path $archive "zone-dumps-old\$source-$stamp"
        # two parts of one zone share a source: the second move would hit the same folder name
        if (Test-Path $old)
        {
            $n = 2
            while (Test-Path "$old-$n") { $n++ }
            $old = "$old-$n"
        }
        Say ("dump ${source}: moving the old dump to $old")
        if (-not $DryRun)
        {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $old) | Out-Null
            Move-Item $dir $old
        }
    }

    # x64zt resolves "zone\<name>.ff" only, so a source zone that lives in hmw-mod\zone has to be
    # copied into GAME\zone for the dump (hmw-mod wins the client's search order, so the copy is
    # never what the game loads) and goes to the archive afterwards
    $ff = Join-Path $zoneDir "$source.ff"
    $copied = $false
    if (-not (Test-Path $ff))
    {
        $hmwFf = Join-Path $hmwZoneDir "$source.ff"
        if (-not (Test-Path $hmwFf)) { throw "source zone $source not found in $zoneDir or $hmwZoneDir" }
        Say ("dump ${source}: copying $hmwFf into GAME\zone for the dump")
        if (-not $DryRun) { Copy-Item $hmwFf $ff }
        $copied = $true
    }
    try
    {
        Say ("dump ${source}: x64zt -dumpzone")
        # W2-b (QUEUE-16): -dump_streamed_image reads imagefile*.pak. Without it a streamed image
        # is dumped as a bare header (name + flags, no pixels): the MWR melee textures came out
        # flat red because every dump so far had skipped the stream data.
        Invoke-ZoneTool @('dumpzone', $source, '-dump_streamed_image') "dump-$source" | Out-Null
    }
    finally
    {
        if ($copied -and (Test-Path $ff) -and -not $DryRun)
        {
            $keep = Join-Path $archive "zone-dump-copies"
            New-Item -ItemType Directory -Force -Path $keep | Out-Null
            Move-Item $ff (Join-Path $keep "$source.ff") -Force
            Say ("dump ${source}: temporary GAME\zone copy moved to $keep")
        }
    }
    if (-not (Test-Path $csv)) { throw "no CSV after dumping $source (expected $csv)" }
    Say ("dump ${source}: {0} rows" -f (Read-ZoneCsv $csv).Count)
    return $csv
}

function Stage-Source([hashtable]$part)
{
    # a part with no source zone: asset files kept in the stage folder (<stage>\<part.stage>\<type>\*)
    # are copied into the dump folder with a generated manifest, so the rest of the pipeline treats
    # them like a dump. A folder contributes one row per asset file (image: *.h1Image, material:
    # *.json, techset: *.techset; other files below the folder are data of those assets), and an
    # optional rows.txt adds rows that have no file of their own (shaders, vertex decls).
    $from = Join-Path $stageRoot $part.stage
    if (-not (Test-Path $from)) { throw "stage folder $from missing (part $($part.part))" }
    $dir = Join-Path $dumpRoot $part.source
    $types = @{ attachments = 'attachment'; weapons = 'weapon'; images = 'image'; materials = 'material'
        techsets = 'techset'; effects = 'fx'; sounds = 'sound'; loaded_sound = 'loaded_sound'
        xmodel = 'xmodel'; xsurface = 'xmodelsurfs'
        # AW source formats (NIGHT2-MODES): an AW model is a .xmb header plus separate .xsb
        # surfaces, an animation is a .xab and a physics preset a .pp - the same files
        # stage-aw-stock-gaps.py ships. Without these two the stager throws on the folder.
        xanim = 'xanim'; physpreset = 'physpreset'
        # AW-LAST A4: a rawfile keeps its path (maps\mp\gametypes\x.gsc -> rawfile,maps/mp/gametypes/x.gsc)
        maps = 'rawfile'
        # streamed images (header + _streamN.pixels) are image rows like images/
        streamed_images = 'image' }
    $assetExt = @{ attachments = '.json'; weapons = '.json'; images = '.h1Image'; materials = '.json'
        techsets = '.techset'; effects = '.json'; sounds = '.json'; loaded_sound = '.json'
        xmodel = '.json'; xsurface = '.json'; streamed_images = '.h1Image'
        xanim = '.xab'; physpreset = '.pp' }
    $rows = New-Object System.Collections.Generic.List[string]
    foreach ($sub in Get-ChildItem $from -Directory)
    {
        if (-not $types.ContainsKey($sub.Name)) { throw "stage ${from}: unsupported folder $($sub.Name)" }
        $type = $types[$sub.Name]
        # MW3-CARDS: the MW3 ports' map cards are DXT `.iwi` files straight from the port's build
        # source (that is what x64zt imports for those zones), so a staged images folder accepts
        # both: `.h1Image` (the H1 dumps) and `.iwi`. Before this, every .iwi card was copied as
        # data without an `image,<name>` row and never reached the zone (the loadscreen check
        # stayed FAIL on all MW3 ports).
        $ext = if ($sub.Name -eq 'images') { @('.h1Image', '.iwi') } else { @($assetExt[$sub.Name]) }
        $ext = @($ext | Where-Object { $_ })
        foreach ($file in Get-ChildItem $sub.FullName -Recurse -File)
        {
            if ($ext.Count -gt 0 -and $file.Extension -notin $ext) { continue }
            $rel = $file.FullName.Substring($sub.FullName.Length).TrimStart('\')
            if ($type -eq 'rawfile')
            {
                $rows.Add(("rawfile,{0}/{1}" -f $sub.Name, ($rel -replace '\\', '/')))
                continue
            }
            $name = $rel -replace '\.[^.]*$', ''
            $rows.Add(("{0},{1}" -f $type, $name))
        }
        foreach ($file in Get-ChildItem $sub.FullName -Recurse -File)
        {
            $rel = $file.FullName.Substring($sub.FullName.Length).TrimStart('\')
            $dst = Join-Path (Join-Path $dir $sub.Name) $rel
            if (-not $DryRun)
            {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                Copy-Item $file.FullName $dst -Force
            }
        }
    }
    $extra = Join-Path $from 'rows.txt'
    if (Test-Path $extra)
    {
        foreach ($line in Get-Content $extra)
        {
            if (-not $line -or $line.StartsWith('#')) { continue }
            $rows.Add($line)
        }
    }
    $csv = Join-Path $dir "$($part.source).csv"
    if (-not $DryRun) { Set-Content -Path $csv -Value $rows -Encoding UTF8 }
    Say ("stage {0}: {1} assets from {2}" -f $part.source, $rows.Count, $from)
    return $csv
}

function Write-Part([string]$zoneName, [hashtable]$part, [string]$csv)
{
    $rows = Read-ZoneCsv $csv
    $selected = switch ($part.filter)
    {
        'all' { $rows }
        'weapon' { $rows | Where-Object { $_.type -eq 'weapon' } }
        'weapon+attachment' { $rows | Where-Object { $_.type -in @('weapon', 'attachment') } }
        'ui' { $rows | Where-Object { $_.type -in @('material', 'image', 'localize') } }
        default { throw "unknown filter $($part.filter)" }
    }
    if ($part.include) { $selected = $selected | Where-Object { $_.name -match $part.include } }
    if ($part.exclude) { $selected = $selected | Where-Object { $_.name -notmatch $part.exclude } }
    # QUEUE-19 part 9: a part can add rows whose assets are not in the source zone's manifest
    # (the crossbow's rendered CAC/header/HUD icons; "type,name").
    if ($part.extra)
    {
        $extra = @($part.extra | ForEach-Object {
            $pair = $_ -split ',', 2
            [pscustomobject]@{ type = $pair[0]; name = $pair[1] }
        })
        $selected = @($selected) + $extra
    }
    # R2/F10 + F11: extra rows from list files (one `type,name` per line; a bare name is a localize
    # key). `extraFile` may list several files, comma separated.
    if ($part.extraFile)
    {
        foreach ($file in ($part.extraFile -split ','))
        {
            $listFile = Join-Path $game $file.Trim()
            if (-not (Test-Path $listFile)) { continue }
            $extra = @(Get-Content $listFile | Where-Object { $_ -and -not $_.StartsWith('#') -and -not $_.StartsWith('//') } | ForEach-Object {
                $line = $_.Trim()
                if ($line -match '^(?<type>[a-z_]+),(?<name>.+)$') {
                    [pscustomobject]@{ type = $Matches.type; name = $Matches.name }
                } else {
                    [pscustomobject]@{ type = 'localize'; name = $line }
                }
            })
            $selected = @($selected) + $extra
        }
    }
    $selected = @($selected | Sort-Object type, name -Unique)
    if ($selected.Count -eq 0) { throw ("part {0} of {1} selected nothing from {2}" -f $part.part, $zoneName, $csv) }

    $outDir = Join-Path $sourceRoot $zoneName
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $out = Join-Path $outDir ($part.part + '.csv')
    $lines = @(
        ("// part `"{0}`" of zone `"{1}`" - {2}" -f $part.part, $zoneName, $part.note),
        ("// source zone `"{0}`", {1} rows; generated by tools\zone\repack.ps1, do not edit by hand" -f $part.source, $selected.Count)
    ) + @($selected | ForEach-Object { if ($_.ref) { "$($_.type),,$($_.name)" } else { "$($_.type),$($_.name)" } })
    if (-not $DryRun) { Set-Content -Path $out -Value $lines -Encoding UTF8 }
    Say ("part {0,-12} {1,5} rows  <- {2}" -f $part.part, $selected.Count, $part.source)
    return [pscustomobject]@{ path = $out; count = $selected.Count; rows = $selected; source = $part.source; staged = [bool]$part.stage; references = @($part.references); keepTransient = [bool]$part.keepTransientRows }
}

function Merge-Parts([string]$zoneName, $parts)
{
    # dedup by (type,name): an image and a material may share a name, and so may a pixel and a
    # vertex shader - the zone CSV lists the type, so those are different assets
    $seen = @{}
    $rows = New-Object System.Collections.Generic.List[string]
    $duplicates = 0
    $transientDropped = 0
    foreach ($p in $parts)
    {
        foreach ($r in $p.rows)
        {
            # Z4: a model that a transient zone provides is not built resident (transients.csv)
            # (except a part that carries resident copies on purpose: keepTransientRows)
            if (-not $p.keepTransient -and $TransientExclude.ContainsKey(($r.type + ',' + $r.name))) { $transientDropped++; continue }
            # A referenced row ("type,,name") is not built: it is declared from a loaded zone. Keep
            # the marker in the merged CSV so zonetool does not build it, and let a built row of the
            # same asset win over a reference.
            $key = if ($r.ref) { "$($r.type),,$($r.name)" } else { "$($r.type),$($r.name)" }
            if ($seen.ContainsKey($key)) { $duplicates++; continue }
            $seen[$key] = $true
            $rows.Add($key)
        }
        # QUEUE-19 part 9: a part can list reference-only rows ("type,,name"), which the zone
        # builder must not build but declare from a loaded zone (the crossbow's MWR hands model).
        foreach ($reference in @($p.references))
        {
            if (-not $reference) { continue }
            if ($seen.ContainsKey($reference)) { continue }
            $seen[$reference] = $true
            $rows.Add($reference)
        }
    }

    # STALL-1B follow-up: an image whose pixel data is streamed lives in the source zone's .pak
    # (dump\<source>\streamed_images\<name>.h1Image). The dependency closure declares the image
    # but does not pack its stream data, so hmw_weapons.pak stayed 0 bytes and ~50 streamed
    # images came up with a NULL pixel base (the hidden Sys_Error dialog = the startup stall).
    # Listing the image row makes x64zt include the stream file.
    $streamed = 0
    $staleStreams = 0
    foreach ($p in $parts)
    {
        $streamDir = Join-Path (Join-Path $dumpRoot $p.source) 'streamed_images'
        if (-not (Test-Path $streamDir)) { continue }
        # Only the images the source zone's own list declares. A dump folder accumulates
        # .h1Image files from earlier dumps (e.g. the old hmw_nightshade build): those carry
        # a header with no valid stream entry, and the engine then creates the texture empty
        # during the next zone's load (the 106 `created empty` lines, N9/ZONE-5).
        $listed = @{}
        $srcCsv = Join-Path (Join-Path $dumpRoot $p.source) ($p.source + '.csv')
        if (Test-Path $srcCsv)
        {
            foreach ($r in Read-ZoneCsv $srcCsv)
            {
                if ($r.type -eq 'image') { $listed[(Get-AssetKey 'image' $r.name)] = $true }
            }
        }
        foreach ($file in Get-ChildItem $streamDir -Filter '*.h1Image')
        {
            $assetKey = Get-AssetKey 'image' $file.BaseName
            if ($listed.Count -gt 0 -and -not $listed.ContainsKey($assetKey)) { $staleStreams++; continue }

            $key = "image,$($file.BaseName)"
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $rows.Add($key)
            $streamed++
        }
    }
    if ($staleStreams -gt 0) { Say ("streamed images: {0} stale file(s) not listed by the source zone skipped" -f $staleStreams) }
    $out = Join-Path $sourceRoot "$zoneName.csv"
    # ZONE-5: drop every asset that another loaded zone already defines. The parts stay
    # generated; nothing here is a hand-edited part file.
    $other = @{}
    $allow = @{}
    if ($DropDuplicates)
    {
        $other = Get-OtherZoneNames $zoneName
        $allow = Get-DuplicateAllowList $AllowList
    }
    $kept = New-Object System.Collections.Generic.List[string]
    $dropped = 0
    $keptByAllow = 0
    foreach ($key in $rows)
    {
        $comma = $key.IndexOf(',')
        $rest = $key.Substring($comma + 1)
        # a reference row ("type,,name") is not built by us - the asset lives in another zone by
        # definition, so it is never a ZONE-5 duplicate.
        $isReference = $rest.StartsWith(',')
        $assetKey = Get-AssetKey $key.Substring(0, $comma) ($rest.TrimStart(','))
        if ($isReference)
        {
            $kept.Add($key)
            continue
        }
        if ($other.ContainsKey($assetKey))
        {
            $allowKey = $key.Substring(0, $comma) + '/' + $key.Substring($comma + 1)
            if ($allow.ContainsKey($allowKey))
            {
                $keptByAllow++
                if ($DryRun) { Say ("allowlist: keep {0}" -f $allowKey) }
            }
            else
            {
                $dropped++
                if ($DryRun) { Say ("drop {0} (also in {1})" -f $assetKey, $other[$assetKey]) }
                continue
            }
        }
        $kept.Add($key)
    }
    $rows = $kept
    Say ("dropped {0} duplicates, kept {1} by allowlist ({2})" -f $dropped, $keptByAllow, $zoneName)
    if ($transientDropped -gt 0) { Say ("dropped {0} row(s) that a transient zone provides ({1})" -f $transientDropped, $zoneName) }
    $header = @(
        ("// zone `"{0}`" - built by tools\zone\repack.ps1 from {1} part files in zone_source\{0}\" -f $zoneName, $parts.Count),
        ("// parts: " + (($parts | ForEach-Object { "{0} ({1} rows)" -f (Split-Path -Leaf $_.path), $_.count }) -join ', ')),
        ("// {0} unique assets ({1} streamed images with their .h1Image data), {2} rows dropped as exact duplicates, {3} dropped as duplicates of another loaded zone" -f $rows.Count, $streamed, $duplicates, $dropped)
    )
    if (-not $DryRun) { Set-Content -Path $out -Value ($header + $rows) -Encoding UTF8 }
    Say ("merged {0}: {1} unique assets, {2} exact duplicates dropped -> {3}" -f $zoneName, $rows.Count, $duplicates, $out)
    return $out
}

function Copy-Source([string]$zoneName, $parts)
{
    $target = Join-Path $zonetoolRoot $zoneName
    if ($Clean -and (Test-Path $target) -and -not $DryRun)
    {
        $old = Join-Path $archive "zonetool-$zoneName-$stamp"
        Say ("clean: moving the old source to $old")
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $old) | Out-Null
        Move-Item $target $old
    }
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    $copied = 0
    $refreshed = 0
    $skipped = 0
    $transientSkipped = 0


    foreach ($p in $parts)
    {
        $src = Get-SourceDir $p.source
        $manifest = Join-Path $src ($p.source + '.csv')
        foreach ($file in Get-ChildItem $src -Recurse -File)
        {
            if ($file.FullName -eq $manifest) { continue }
            $rel = $file.FullName.Substring($src.Length).TrimStart('\')
            # a dump also contains a nested <zone>\<zone>.csv (x64zt writes the manifest twice)
            # and a stray 28-byte extensionless file named after the zone; neither belongs in the
            # source (the latter lands on a directory of the same name and breaks the copy)
            if ($rel -like "$($p.source)\*") { continue }
            if ($file.Name -eq $p.source -or $file.Name -eq ($p.source + '.csv')) { continue }
            # Z4: a model that a transient zone provides must not exist in the source tree - the
            # def still names it, so x64zt would pull it in as a dependency and build it resident
            if ($TransientExclude.Count -gt 0 -and -not $p.keepTransient)
            {
                $key = Get-TransientSourceKey $rel
                if ($key -and $TransientExclude.ContainsKey($key)) { $transientSkipped++; continue }
            }
            $dst = Join-Path $target $rel
            # a staged part is the only source of its files: its copy replaces an older one.
            # QUEUE-21 part 4: a *newer* source file also replaces an older copy - the icon
            # re-render writes new TGAs into work\icons (the mwx_fixes source) and the zone kept
            # the first copy for ever, so 43 icons never reached the game (P226/MP412 "half size").
            # Q20 2g: the refresh is for IMAGES only. Any other newer file (a material/techset json
            # from another zone's dump, e.g. the h2 fx materials) would replace this zone's own and
            # the build then wants a techset the zone does not carry ("stateinfo ... are missing").
            if ((Test-Path $dst) -and -not $p.staged)
            {
                $existing = Get-Item $dst
                $isImage = $file.Extension -in @('.tga', '.h1Image', '.dds', '.png')
                if (-not $isImage -or $existing.LastWriteTime -ge $file.LastWriteTime) { $skipped++; continue }
                $refreshed++
            }
            if (-not $DryRun)
            {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                # a dump can hold stray root files (x64zt writes a 28-byte file named after the
                # zone, and the manifest twice); a copy that cannot be placed is not an asset
                try { Copy-Item $file.FullName $dst -ErrorAction Stop }
                catch { $skipped++; continue }
            }
            $copied++
        }
    }
    Say ("source {0}: {1} files copied, {2} refreshed (newer source), {3} already present" -f $zoneName, $copied, $refreshed, $skipped)
    if ($transientSkipped -gt 0) { Say ("source {0}: {1} transient model file(s) not copied" -f $zoneName, $transientSkipped) }

    # Z4: an older tree can still hold a model that now lives in a transient (the pilot moved the
    # first ones by hand); move the stale copies out so the def's dependency never resolves here
    if ($TransientExclude.Count -gt 0)
    {
        $stale = 0
        $old = Join-Path $archive ((Get-Date -Format 'yyyy-MM-dd') + "_z4-transient-sources\$zoneName")
        $kept = @{}
        foreach ($p in $parts) { if ($p.keepTransient) { foreach ($r in $p.rows) { $kept[($r.type + ',' + $r.name)] = $true } } }
        foreach ($key in $TransientExclude.Keys)
        {
            if ($kept.ContainsKey($key)) { continue }
            $pair = $key.Split(',')
            $rel = if ($pair[0] -eq 'xmodel') { "xmodel\$($pair[1]).xmb" }
                   elseif ($pair[0] -eq 'xmodelsurfs') { "xsurface\$($pair[1]).xsb" }
                   else { $null }
            if (-not $rel) { continue }
            $file = Join-Path $target $rel
            if (-not (Test-Path $file)) { continue }
            $stale++
            if ($DryRun) { continue }
            New-Item -ItemType Directory -Force -Path (Join-Path $old (Split-Path -Parent $rel)) | Out-Null
            Move-Item $file (Join-Path $old $rel) -Force
        }
        if ($stale -gt 0)
        {
            Say ("source {0}: {1} stale transient model file(s) moved to {2}" -f $zoneName, $stale, $old)
            if (-not $DryRun)
            {
                Add-Content -Path (Join-Path $archive 'README.md') -Value ("| ``{0}_z4-transient-sources`` | {1} | ``GAME\zonetool\{2}`` | stale copies of models that now live in per-gun transient zones | the def names them, so x64zt built them resident again (Z4) | {3} files |" -f
                    (Get-Date -Format 'yyyy-MM-dd'), (Get-Date -Format 'd MMM yyyy'), $zoneName, $stale)
            }
        }
    }

    # W2-b (QUEUE-16): an image whose pixels are streamed also has a bare `images\<name>.h1Image`
    # header in the dump (x64zt writes both when the dump did not read imagefile*.pak). x64zt's
    # gfx_image::parse() tries `images\` first and only then `streamed_images\`, so the bare header
    # wins and the texture loads without pixels (flat red in the CAC/menu). Drop the bare copy
    # whenever a streamed copy of the same image exists; the streamed one carries the data.
    $shadowed = 0
    $streamRoot = Join-Path $target 'streamed_images'
    if (Test-Path $streamRoot)
    {
        foreach ($file in Get-ChildItem $streamRoot -Filter '*.h1Image')
        {
            $bare = Join-Path (Join-Path $target 'images') ($file.BaseName + '.h1Image')
            if (-not (Test-Path $bare)) { continue }
            $shadowed++
            if ($DryRun) { Say ("shadowed image: {0} (bare header dropped, streamed copy kept)" -f $file.BaseName); continue }
            $old = Join-Path $archive ("zone-source-shadowed-images\$zoneName-" + $stamp)
            New-Item -ItemType Directory -Force -Path $old | Out-Null
            Move-Item $bare (Join-Path $old ($file.BaseName + '.h1Image')) -Force
        }
    }
    if ($shadowed -gt 0) { Say ("source {0}: {1} bare image header(s) shadowed by a streamed copy dropped" -f $zoneName, $shadowed) }

    # Q17 (3 Dec 2026): an image that is still a bare header here (size = 123 + name length: no
    # pixels, no stream) came from a dump of a zone that only references it. Built into our zone,
    # the engine never creates its texture and the GfxImage keeps header bytes where the shader
    # view belongs: SetShaderResources got 0x487100130000FFFF and the h2_usr preview crashed in
    # d3d11 (dumps 19-26-55, 20-55-30; same value every time). Write them as references
    # (`image,,<name>`): 60 of the 100 resolve from zones loaded before hmw_weapons (common_mp,
    # code_post_gfx_mp, hmw_smg, ...); the other 40 are references in their HMW source zones too
    # (hmw_nightshade, hmw_mwr_weapons, ...: no pixels, no stream), the same as in stock HMW.
    $imageDir = Join-Path $target 'images'
    $bareNames = New-Object System.Collections.Generic.List[string]
    if (Test-Path $imageDir)
    {
        foreach ($file in Get-ChildItem $imageDir -Filter '*.h1Image')
        {
            if ($file.Length -ne (123 + $file.BaseName.Length)) { continue }
            $bareNames.Add($file.BaseName)
            if ($DryRun) { continue }
            $old = Join-Path $archive ("zone-source-bare-images\$zoneName-" + $stamp)
            New-Item -ItemType Directory -Force -Path $old | Out-Null
            Move-Item $file.FullName (Join-Path $old $file.Name) -Force
        }
    }
    if ($bareNames.Count -gt 0)
    {
        $csvPath = Join-Path $sourceRoot "$zoneName.csv"
        $bareKeys = @{}
        foreach ($n in $bareNames) { $bareKeys[(Get-AssetKey 'image' $n)] = $true }
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($n in $bareNames) { $lines.Add("image,,$n") }
        foreach ($line in [IO.File]::ReadAllLines($csvPath))
        {
            $parts2 = $line.Split(',')
            if ($parts2.Length -ge 2 -and $parts2[0] -eq 'image' -and $bareKeys.ContainsKey((Get-AssetKey 'image' $parts2[1]))) { continue }
            $lines.Add($line)
        }
        if (-not $DryRun) { [IO.File]::WriteAllLines($csvPath, $lines) }
        Say ("source {0}: {1} bare image header(s) written as references to the loaded copies" -f $zoneName, $bareNames.Count)
    }
    return $target
}

function Edit-PartSource([string]$zoneName, $parts)
{
    # QUEUE-19 part 3: the CAC asks Engine.DoesWeaponSupportAttachment(<ref>_mp, attach) with the
    # attach1..4 names of mp/attachkits.csv, so a weapon def must list the kit's name. Some HMW
    # DLC defs list the AW asset name (iw5heartbeat) while the kit uses heartbeat, which hid the
    # kit on h2_cm901/as50/l118a/msr/iw5acr (h2_g36c already used heartbeat). Rename after
    # Copy-Source, on the part's own weapon JSONs only - never by hand, and every rebuild redoes it.
    # QUEUE-19 part 4c: $DEF_RENAMES applies whole-string fixes (the Sarsaparilla model) the same way.
    $has_attach = $ATTACH_RENAMES.ContainsKey($zoneName)
    $has_def = $DEF_RENAMES.ContainsKey($zoneName)
    $has_material = $MATERIAL_FIXES.ContainsKey($zoneName)
    $has_transient = $TransientDefs.Count -gt 0
    $has_icons = $ICON_IMAGES.ContainsKey($zoneName)
    if (-not $has_attach -and -not $has_def -and -not $has_material -and -not $has_transient -and -not $has_icons) { return }
    $target = Join-Path $zonetoolRoot $zoneName
    if ($has_icons)
    {
        # 7 Dec: HMW CAC icons re-rendered in the MWR style (render-hmw-icons.ps1). x64-zt prefers
        # images\<name>.h1Image over a .tga of the same name, so the copied dump image moves out of
        # images\ (into _replaced\, this build copy only) and the TGA takes its name; the HMW
        # material keeps pointing at the same image name.
        $changed = 0
        foreach ($image in $ICON_IMAGES[$zoneName])
        {
            $tga = Join-Path $IconDir ($image + '.tga')
            $old = Join-Path (Join-Path $target 'images') ($image + '.h1Image')
            if (-not (Test-Path $tga) -or -not (Test-Path $old)) { continue }
            if (-not $DryRun)
            {
                $aside = Join-Path $target '_replaced'
                New-Item -ItemType Directory -Force -Path $aside | Out-Null
                Move-Item -Force $old (Join-Path $aside ($image + '.h1Image'))
                Copy-Item -Force $tga (Join-Path (Join-Path $target 'images') ($image + '.tga'))
            }
            $changed++
        }
        Say ("post icons: {0} CAC icon image(s) replaced ({1})" -f $changed, $zoneName)
    }
    if ($has_transient)
    {
        # Z4: the def's models stream from a transient zone, so the engine must request them; the
        # def lives in whichever startup zone carries it (a source dump can feed several zones)
        $changed = 0
        foreach ($def in $TransientDefs)
        {
            $file = Join-Path (Join-Path $target 'weapons') ($def + '.json')
            if (-not (Test-Path $file)) { continue }
            $text = [IO.File]::ReadAllText($file)
            if ($text -notmatch '"hasTransientModels": false') { continue }
            if (-not $DryRun)
            {
                [IO.File]::WriteAllText($file, $text.Replace('"hasTransientModels": false',
                    '"hasTransientModels": true'), (New-Object System.Text.UTF8Encoding($false)))
            }
            $changed++
        }
        if ($changed -gt 0) { Say ("post transient: {0} def(s) flagged hasTransientModels ({1})" -f $changed, $zoneName) }
    }
    if ($ANIM_HEIGHTS.ContainsKey($zoneName))
    {
        foreach ($anim in $ANIM_HEIGHTS[$zoneName].Keys)
        {
            $file = Join-Path (Join-Path $target 'xanim') ($anim + '.xab')
            if (-not (Test-Path $file)) { throw "xanim $anim is missing in $target" }
            $fix = $ANIM_HEIGHTS[$zoneName][$anim]
            $bytes = [IO.File]::ReadAllBytes($file)
            # the track: 08 01 06 00 00 00, then min x/y/z and step x/y/z
            if ([BitConverter]::ToString($bytes, $fix.offset - 14, 6) -ne '08-01-06-00-00-00') { throw "${anim}: unexpected layout" }
            if ($fix.ContainsKey('min')) { [BitConverter]::GetBytes([single]$fix.min).CopyTo($bytes, $fix.offset) }
            if ($fix.ContainsKey('step')) { [BitConverter]::GetBytes([single]$fix.step).CopyTo($bytes, $fix.offset + 12) }
            if (-not $DryRun) { [IO.File]::WriteAllBytes($file, $bytes) }
            Say ("post anim: {0} ADS height set" -f $anim)
        }
    }
    foreach ($p in $parts)
    {
        $partName = [IO.Path]::GetFileNameWithoutExtension($p.path)
        if ($has_material -and $MATERIAL_FIXES[$zoneName].ContainsKey($partName))
        {
            # QUEUE-19 part 4b: material JSON edits (techset swap, constant removal) on the part's
            # own material files, redone on every rebuild. N36: the keys are looked up directly
            # (the crossbow's camo material is generated into the dump and added to the zone by
            # the transient-material step, so it is not in the part's own row list).
            $fixes = $MATERIAL_FIXES[$zoneName][$partName]
            $changed = 0
            foreach ($name in $fixes.Keys)
            {
                $file = Join-Path (Join-Path $target 'materials') ($name + '.json')
                if (-not (Test-Path $file)) { continue }
                $json = [IO.File]::ReadAllText($file) | ConvertFrom-Json
                $fix = $fixes[$name]
                if ($fix.techset) { $json.'techniqueSet->name' = $fix.techset }
                if ($fix.drop_constants -and $json.constantTable)
                {
                    $json.constantTable = @($json.constantTable | Where-Object { $_.name -notin $fix.drop_constants })
                }
                if ($fix.add_envbrdf -and -not (@($json.textureTable) | Where-Object { $_.typeHash -eq 3447584578 }))
                {
                    $slot = [pscustomobject]@{ image = '~envbrdflut_ggx_16-rg'; semantic = 15; samplerState = 226
                        lastCharacter = 116; firstCharacter = 101; typeHash = 3447584578 }
                    $json.textureTable = @(@($json.textureTable) + $slot | Sort-Object { [uint32]$_.typeHash })
                }
                if ($fix.state_from)
                {
                    # the new techset has no state/constant files for this material: take the donor's
                    foreach ($kind in @('state', 'constantbuffer'))
                    {
                        $dir = Join-Path $target "techsets\$kind\$($fix.techset)"
                        $donor = Join-Path $dir ($fix.state_from -replace '/', '\')
                        foreach ($src in @(Get-ChildItem (Split-Path -Parent $donor) -Filter ((Split-Path -Leaf $donor) + '.*')))
                        {
                            $dst = Join-Path $dir (($name -replace '/', '\') + $src.Extension)
                            if (-not $DryRun) { Copy-Item $src.FullName $dst -Force }
                        }
                    }
                }
                if (-not $DryRun)
                {
                    [IO.File]::WriteAllText($file, ($json | ConvertTo-Json -Depth 12),
                        (New-Object System.Text.UTF8Encoding($false)))
                }
                $changed++
                Say ("post {0}: material {1}" -f $partName, $name)
            }
            if ($changed -gt 0) { Say ("post {0}: {1} material(s) edited" -f $partName, $changed) }
        }
        if ($has_attach -and $ATTACH_RENAMES[$zoneName].ContainsKey($partName))
        {
            $map = $ATTACH_RENAMES[$zoneName][$partName]
            $changed = 0
            foreach ($r in $p.rows)
            {
                if ($r.type -ne 'weapon') { continue }
                $file = Join-Path (Join-Path $target 'weapons') ($r.name + '.json')
                if (-not (Test-Path $file)) { continue }
                $text = [IO.File]::ReadAllText($file)
                $m = [regex]::Match($text, '"attachments"\s*:\s*\[(?<list>[\s\S]*?)\]')
                if (-not $m.Success) { continue }
                $list = $m.Groups['list'].Value
                $new = $list
                foreach ($key in $map.Keys)
                {
                    $new = $new -replace ('"' + [regex]::Escape($key) + '"'), ('"' + $map[$key] + '"')
                }
                if ($new -eq $list) { continue }
                $text = $text.Substring(0, $m.Groups['list'].Index) + $new +
                    $text.Substring($m.Groups['list'].Index + $m.Groups['list'].Length)
                if (-not $DryRun) { [IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding($false))) }
                $changed++
                Say ("post {0}: attachments of {1}" -f $partName, $r.name)
            }
            if ($changed -gt 0) { Say ("post {0}: {1} weapon def(s) renamed" -f $partName, $changed) }
        }
        if ($has_def -and $DEF_RENAMES[$zoneName].ContainsKey($partName))
        {
            $refs = $DEF_RENAMES[$zoneName][$partName]
            $changed = 0
            foreach ($r in $p.rows)
            {
                if ($r.type -ne 'weapon' -or -not $refs.ContainsKey($r.name)) { continue }
                $file = Join-Path (Join-Path $target 'weapons') ($r.name + '.json')
                if (-not (Test-Path $file)) { continue }
                $text = [IO.File]::ReadAllText($file)
                $new = $text
                foreach ($key in $refs[$r.name].Keys)
                {
                    # QUEUE-19 premerge: match the quoted whole string (like $ATTACH_RENAMES), so a
                    # longer name that contains the key is never rewritten.
                    $new = $new.Replace(('"' + $key + '"'), ('"' + $refs[$r.name][$key] + '"'))
                }
                if ($new -eq $text) { continue }
                if (-not $DryRun) { [IO.File]::WriteAllText($file, $new, (New-Object System.Text.UTF8Encoding($false))) }
                $changed++
                Say ("post {0}: model fields of {1}" -f $partName, $r.name)
            }
            if ($changed -gt 0) { Say ("post {0}: {1} def(s) rewritten" -f $partName, $changed) }
        }
        if ($DEF_ATTACH_ADD.ContainsKey($zoneName) -and $DEF_ATTACH_ADD[$zoneName].ContainsKey($partName))
        {
            $adds = $DEF_ATTACH_ADD[$zoneName][$partName]
            $changed = 0
            foreach ($r in $p.rows)
            {
                if ($r.type -ne 'weapon' -or -not $adds.ContainsKey($r.name)) { continue }
                $file = Join-Path (Join-Path $target 'weapons') ($r.name + '.json')
                if (-not (Test-Path $file)) { continue }
                $text = [IO.File]::ReadAllText($file)
                $list = New-Object System.Collections.Generic.List[string]
                $m = [regex]::Match($text, '"attachments":\s*(null|\[(?<body>[^\]]*)\])')
                if (-not $m.Success) { throw "post ${partName}: no attachments field in $file" }
                if ($m.Groups['body'].Success)
                {
                    foreach ($q in [regex]::Matches($m.Groups['body'].Value, '"([^"]+)"')) { $list.Add($q.Groups[1].Value) }
                }
                $before = $list.Count
                foreach ($a in $adds[$r.name]) { if (-not $list.Contains($a)) { $list.Add($a) } }
                if ($list.Count -eq $before) { continue }
                $json = '"attachments": [' + (($list | ForEach-Object { "`n        `"$_`"" }) -join ',') + "`n    ]"
                $new = $text.Substring(0, $m.Index) + $json + $text.Substring($m.Index + $m.Length)
                if (-not $DryRun) { [IO.File]::WriteAllText($file, $new, (New-Object System.Text.UTF8Encoding($false))) }
                $changed++
                Say ("post {0}: {1} attachment(s) added to {2}" -f $partName, ($list.Count - $before), $r.name)
            }
            if ($changed -gt 0) { Say ("post {0}: {1} def attachment list(s) widened" -f $partName, $changed) }
        }
        if ($ATTACH_HIDE_TAGS.ContainsKey($zoneName) -and $ATTACH_HIDE_TAGS[$zoneName].ContainsKey($partName))
        {
            # CP1-CROSSBOW-2: write hideTags into the staged attachment JSONs (the kits' own files,
            # never the dump). The asset keeps four slots; existing tags stay, new ones fill the rest.
            $tags = $ATTACH_HIDE_TAGS[$zoneName][$partName]
            $changed = 0
            foreach ($r in $p.rows)
            {
                if ($r.type -ne 'attachment' -or -not $tags.ContainsKey($r.name)) { continue }
                $file = Join-Path (Join-Path $target 'attachments') ($r.name + '.json')
                if (-not (Test-Path $file)) { continue }
                $json = [IO.File]::ReadAllText($file) | ConvertFrom-Json
                $list = New-Object System.Collections.Generic.List[string]
                foreach ($t in @($json.hideTags)) { if ($t) { $list.Add([string]$t) } }
                $add = @($tags[$r.name] | Where-Object { $list -notcontains $_ })
                if ($add.Count -eq 0) { continue }
                foreach ($t in $add) { $list.Add($t) }
                while ($list.Count -lt 4) { $list.Add('') }
                $json.hideTags = @($list)
                if (-not $DryRun)
                {
                    [IO.File]::WriteAllText($file, ($json | ConvertTo-Json -Depth 12),
                        (New-Object System.Text.UTF8Encoding($false)))
                }
                $changed++
                Say ("post {0}: {1} hides {2}" -f $partName, $r.name, ($add -join ','))
            }
            if ($changed -gt 0) { Say ("post {0}: {1} attachment hideTags written" -f $partName, $changed) }
        }
    }
}

function Build-Zone([string]$zoneName)
{
    # PT-FIX-3: drop the materials nothing references (tools\zone\unreferenced-materials.txt, made by
    # tools\parity\material-closure.py). The material asset pool (17,536) is nearly full with the full
    # content set; these rows are the proven-unused part of it. Delete the file and rebuild to undo.
    $dropFile = Join-Path $PSScriptRoot 'unreferenced-materials.txt'
    $dropCsv = Join-Path $sourceRoot "$zoneName.csv"
    if ((Test-Path $dropFile) -and (Test-Path $dropCsv) -and -not $DryRun)
    {
        $drop = @{}
        foreach ($l in [IO.File]::ReadAllLines($dropFile))
        {
            $l = $l.Trim()
            if ($l -and -not $l.StartsWith('//')) { $drop[$l.ToLower()] = $true }
        }
        if ($drop.Count -gt 0)
        {
            $kept = New-Object System.Collections.Generic.List[string]
            $removed = 0
            foreach ($line in [IO.File]::ReadAllLines($dropCsv))
            {
                if ($line -and -not $line.StartsWith('//'))
                {
                    $p2 = $line.Split(',')
                    if ($p2[0] -eq 'material' -and $drop.ContainsKey($p2[-1].Trim().ToLower())) { $removed++; continue }
                }
                $kept.Add($line)
            }
            if ($removed -gt 0)
            {
                Copy-Item $dropCsv "$dropCsv.bak-$stamp" -Force
                [IO.File]::WriteAllLines($dropCsv, $kept)
                Say ("drop: {0} unreferenced material row(s) removed from {1}" -f $removed, $zoneName)
            }
        }
    }

    # Hard rule (user, 9 Dec): an asset may leave a zone only when it is on the approved removal
    # list (tools\zone\removals-approved.txt, name<TAB>reason, Claude reviews it). Compare the final
    # build list with the previous build and stop on any name that vanished without approval.
    $snapshot = Join-Path $sourceRoot "$zoneName.assets.txt"
    $approvedRemovals = @{}
    $removedFile = Join-Path $PSScriptRoot 'removals-approved.txt'
    if (Test-Path $removedFile)
    {
        foreach ($l in [IO.File]::ReadAllLines($removedFile))
        {
            if ($l -and -not $l.StartsWith('//')) { $approvedRemovals[(($l -split "`t")[0]).Trim()] = $true }
        }
    }
    if ((Test-Path $dropCsv) -and -not $DryRun)
    {
        $newNames = @([IO.File]::ReadAllLines($dropCsv) | Where-Object { $_ -and -not $_.StartsWith('//') } |
            ForEach-Object { ($_ -split ',')[-1].Trim() } | Where-Object { $_ })
        if (Test-Path $snapshot)
        {
            $gone = @([IO.File]::ReadAllLines($snapshot) | Where-Object { $_ -and $newNames -notcontains $_ })
            $unapproved = @($gone | Where-Object { -not $approvedRemovals.ContainsKey($_) })
            if ($unapproved.Count -gt 0)
            {
                throw ("zone {0}: {1} asset(s) vanished without an approved removal (tools\zone\removals-approved.txt): {2}" -f
                    $zoneName, $unapproved.Count, ($unapproved[0..([Math]::Min(7, $unapproved.Count - 1))] -join ', '))
            }
            if ($gone.Count -gt 0) { Say ("asset removals approved: {0} name(s) of {1}" -f $gone.Count, $zoneName) }
        }
        $newNames | Set-Content $snapshot -Encoding UTF8
    }

    # CLEAN-FIX-5 item 1: a ported techset without its shaders wins over the map's own copy and draws
    # that map's props flat. Stop before the build.
    if (-not $DryRun)
    {
        $pythonExe = if ($env:PYTHON) { $env:PYTHON } else { 'F:\hmw-workspace\tools\python\python.exe' }
        $overlap = & $pythonExe (Join-Path $PSScriptRoot 'check-techset-overlap.py') $zoneName
        if ($LASTEXITCODE -ne 0) { throw ("zone {0}: techsets without shaders:`n{1}" -f $zoneName, ($overlap -join "`n")) }
        Say ("techsets: {0}" -f ($overlap | Select-Object -Last 1))
    }

    # the backup is a copy, so the old .ff is still in place when x64zt starts: a build that dies
    # (or a killed process) used to leave it there and the old Test-Path check called that a
    # success with the old size. Keep the timestamp and require the build to rewrite the file.
    $before = @{}
    foreach ($ext in @('ff', 'pak'))
    {
        $file = Join-Path $zoneDir "$zoneName.$ext"
        if (Test-Path $file)
        {
            $bak = "$file.bak-$stamp"
            Say ("backup {0} -> {1}" -f $file, (Split-Path -Leaf $bak))
            if (-not $DryRun) { Copy-Item $file $bak }
            $before[$ext] = (Get-Item $file).LastWriteTimeUtc
        }
    }
    $started = (Get-Date).ToUniversalTime()
    Say ("build {0}: x64zt buildzone" -f $zoneName)
    Invoke-ZoneTool @('buildzone', $zoneName) "build-$zoneName" | Out-Null
    # CLEAN/Z1: x64zt always writes GAME\zone\<name>.ff/.pak; our zones live in GAME\mwx\zone
    # (registered first in filesystem.cpp), so move the fresh output there before checking it.
    $builtDir = Join-Path $game 'zone'
    foreach ($ext in @('ff', 'pak'))
    {
        $built = Join-Path $builtDir "$zoneName.$ext"
        if ((Test-Path $built) -and ((Get-Item $built).LastWriteTimeUtc -ge $started))
        {
            Move-Item $built (Join-Path $zoneDir "$zoneName.$ext") -Force
        }
    }
    $ff = Join-Path $zoneDir "$zoneName.ff"
    $rewritten = (Test-Path $ff) -and ((Get-Item $ff).LastWriteTimeUtc -ge $started) -and
        (-not $before.ContainsKey('ff') -or (Get-Item $ff).LastWriteTimeUtc -ne $before['ff'])
    if (-not $rewritten)
    {
        # x64zt exited without writing: put the previous zone back and fail, do not report the
        # old file as a fresh build
        foreach ($ext in @('ff', 'pak'))
        {
            $bak = (Join-Path $zoneDir "$zoneName.$ext.bak-$stamp")
            if (Test-Path $bak)
            {
                Copy-Item $bak (Join-Path $zoneDir "$zoneName.$ext") -Force
                Say ("build {0}: restored the previous {1} from {2}" -f $zoneName, $ext, (Split-Path -Leaf $bak))
            }
        }
        throw ("x64zt did not rewrite $ff (the build failed or was killed; the previous zone is back)")
    }
    $pak = Join-Path $zoneDir "$zoneName.pak"
    $size = (Get-Item $ff).Length / 1MB
    if (Test-Path $pak) { Say ("built {0}: {1:N1} MB + pak {2:N1} MB" -f $zoneName, $size, ((Get-Item $pak).Length / 1MB)) }
    else { Say ("built {0}: {1:N1} MB (no pak)" -f $zoneName, $size) }
}

# --- Z3: cross-zone placement between the 4 new content zones -----------------------------------
# The 4 zones load in this order; a duplicate asset keeps its DATA only in the earliest zone that
# defines it and every later zone gets a reference row ("type,,name"). When the copies differ, the
# data kept is today's winner: the copy from the HMW zone the game loads later. Content that our
# current hmw_weapons zone carries (nightshade/MWR/AW/DLC dumps, staged parts) maps to hmw_weapons.
$TODAY_ORDER = @('hmw_killstreak', 'hmw_attachments', 'hmw_ar1', 'hmw_smg', 'hmw_shotgun',
    'hmw_rangers', 'hmw_weapons', 'hmw_dlc_factions')
$NEW_ORDER = @('mwx_attachments', 'mwx_gameplay', 'mwx_weapons', 'mwx_factions')
# asset type -> source tree directory (a dump keeps every type in its own directory)
$TYPE_DIRS = @{ attachment = 'attachments'; fx = 'effects'; image = 'images'; loaded_sound = 'loaded_sound'
    lpfcurve = 'lpfcurve'; material = 'materials'; phys_collmap = 'physcollmap'; physpreset = 'physpreset'
    reverbsendcurve = 'reverbsendcurve'; sndcontext = 'sndcontext'; sndcurve = 'sndcurve'; sound = 'sounds'
    techset = 'techsets'; tracer = 'tracer'; vehicle = 'vehicles'; weapon = 'weapons'; xanim = 'xanim'
    xmodel = 'xmodel'; xmodelsurfs = 'xsurface' }

function Get-PlacementPlan($zoneParts)
{
    # per target: asset -> source zone of the first part that lists it (Copy-Source keeps the first
    # copy, so that part's dump is the data in the zone's source tree)
    $prov = @{}
    foreach ($zoneName in $zoneParts.Keys)
    {
        $map = @{}
        foreach ($p in $zoneParts[$zoneName])
        {
            foreach ($r in $p.rows)
            {
                if ($r.ref) { continue }
                $key = "$($r.type),$($r.name)"
                if (-not $map.ContainsKey($key)) { $map[$key] = $p.source }
            }
        }
        $prov[$zoneName] = $map
    }
    $weaponSources = @($PARTS['hmw_weapons'] | ForEach-Object { $_.source })
    $plan = New-Object System.Collections.Generic.List[object]
    $keys = @{}
    foreach ($zoneName in $NEW_ORDER)
    {
        if (-not $prov.ContainsKey($zoneName)) { continue }
        foreach ($k in $prov[$zoneName].Keys) { $keys[$k] = 1 }
    }
    foreach ($key in $keys.Keys)
    {
        $zones = @($NEW_ORDER | Where-Object { $prov.ContainsKey($_) -and $prov[$_].ContainsKey($key) })
        if ($zones.Count -lt 2) { continue }
        $earliest = $zones | Sort-Object { $NEW_ORDER.IndexOf($_) } | Select-Object -First 1
        $winner = $null
        $bestToday = -1
        $bestPart = 9999
        foreach ($zoneName in $zones)
        {
            $source = $prov[$zoneName][$key]
            $today = if ($TODAY_ORDER -contains $source) { $TODAY_ORDER.IndexOf($source) }
                else { $TODAY_ORDER.IndexOf('hmw_weapons') }
            # two parts of our zone: the earlier part in the current hmw_weapons list is the copy
            # Merge-Parts kept today
            $part = [array]::IndexOf($weaponSources, $source)
            if ($part -lt 0) { $part = 9999 }
            if ($today -gt $bestToday -or ($today -eq $bestToday -and $part -lt $bestPart))
            {
                $winner = $zoneName
                $bestToday = $today
                $bestPart = $part
            }
        }
        $split = $key.Split(',', 2)
        $plan.Add([pscustomobject]@{ type = $split[0]; name = $split[1]; key = $key
                earliest = $earliest; winner = $winner; zones = $zones })
    }
    return $plan
}

function Set-PlacementRows($plan)
{
    $rewrite = @{}
    foreach ($zoneName in $NEW_ORDER) { $rewrite[$zoneName] = @{} }
    foreach ($e in $plan)
    {
        $rewrite[$e.earliest][$e.key] = "$($e.type),$($e.name)"
        foreach ($zoneName in $e.zones)
        {
            if ($zoneName -ne $e.earliest) { $rewrite[$zoneName][$e.key] = "$($e.type),,$($e.name)" }
        }
    }
    $total = 0
    foreach ($zoneName in $NEW_ORDER)
    {
        $csv = Join-Path $sourceRoot "$zoneName.csv"
        if (-not (Test-Path $csv)) { continue }
        $map = $rewrite[$zoneName]
        $out = New-Object System.Collections.Generic.List[string]
        $changed = 0
        foreach ($line in (Get-Content $csv))
        {
            if (-not $line -or $line.StartsWith('//')) { $out.Add($line); continue }
            $p = $line -split ',', 3
            $key = if ($p.Count -ge 3 -and $p[1] -eq '') { "$($p[0]),$($p[2])" } else { "$($p[0]),$($p[1])" }
            if ($map.ContainsKey($key))
            {
                if ($map[$key] -ne $line) { $changed++ }
                $out.Add($map[$key])
            }
            else { $out.Add($line) }
        }
        if (-not $DryRun) { Set-Content -Path $csv -Value $out -Encoding UTF8 }
        Say ("placement rows {0}: {1} row(s) rewritten" -f $zoneName, $changed)
        $total += $changed
    }
    Say ("placement: {0} asset(s) in more than one zone, {1} row(s) rewritten" -f $plan.Count, $total)
}

function Get-ZoneFileIndex([string]$zoneName)
{
    $root = Join-Path $zonetoolRoot $zoneName
    $idx = @{}
    if (-not (Test-Path $root)) { return $idx }
    foreach ($file in Get-ChildItem $root -Recurse -File -ErrorAction SilentlyContinue)
    {
        $rel = $file.FullName.Substring($root.Length).TrimStart('\')
        $parts = $rel -split '\\', 2
        if ($parts.Count -lt 2) { continue }
        if ($parts[0] -eq 'streamed_images')
        {
            $key = 'streamed|' + (($file.BaseName -replace '_stream\d+$', '').ToLowerInvariant())
        }
        else
        {
            $key = $parts[0].ToLowerInvariant() + '|' + (($parts[1] -replace '\.[^.]*$', '').ToLowerInvariant())
        }
        if (-not $idx.ContainsKey($key)) { $idx[$key] = New-Object System.Collections.Generic.List[object] }
        $idx[$key].Add([pscustomobject]@{ rel = $rel; file = $file.FullName })
    }
    return $idx
}

function Move-PlacementData($plan)
{
    $indexes = @{}
    foreach ($zoneName in $NEW_ORDER) { $indexes[$zoneName] = Get-ZoneFileIndex $zoneName }
    $archiveRoot = Join-Path $archive '2026-12-05_z3-placement'
    $moved = 0; $archived = 0; $noFiles = 0; $noDir = 0
    foreach ($e in $plan)
    {
        if ($e.earliest -eq $e.winner) { continue }
        $dir = $TYPE_DIRS[$e.type]
        if (-not $dir) { $noDir++; continue }
        $name = $e.name.ToLowerInvariant()
        $winKey = $dir.ToLowerInvariant() + '|' + $name
        $win = @()
        if ($indexes[$e.winner].ContainsKey($winKey)) { $win += $indexes[$e.winner][$winKey] }
        if ($e.type -eq 'image' -and $indexes[$e.winner].ContainsKey('streamed|' + $name))
        { $win += $indexes[$e.winner]['streamed|' + $name] }
        if ($win.Count -eq 0) { $noFiles++; continue }
        $winRels = @{}
        foreach ($f in $win) { $winRels[$f.rel.ToLowerInvariant()] = 1 }
        $earliestRoot = Join-Path $zonetoolRoot $e.earliest
        # the losing copy's files that the winner does not have: archive them (never delete)
        $lose = @()
        if ($indexes[$e.earliest].ContainsKey($winKey)) { $lose += $indexes[$e.earliest][$winKey] }
        if ($e.type -eq 'image' -and $indexes[$e.earliest].ContainsKey('streamed|' + $name))
        { $lose += $indexes[$e.earliest]['streamed|' + $name] }
        foreach ($f in $lose)
        {
            if ($winRels.ContainsKey($f.rel.ToLowerInvariant())) { continue }
            $to = Join-Path $archiveRoot ($e.earliest + '\' + $f.rel)
            if (-not $DryRun)
            {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
                Move-Item $f.file $to -Force
            }
            $archived++
        }
        foreach ($f in $win)
        {
            $dst = Join-Path $earliestRoot $f.rel
            if (-not $DryRun)
            {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                Copy-Item $f.file $dst -Force
            }
            $moved++
        }
    }
    Say ("placement data: {0} file(s) copied into the earliest zone, {1} losing file(s) archived, {2} asset(s) with no source file, {3} with no type dir" -f
        $moved, $archived, $noFiles, $noDir)
    if ($archived -gt 0 -and -not $DryRun)
    {
        Add-Content -Path (Join-Path $archive 'README.md') -Value ("| 2026-12-05_z3-placement | {0} | losing copies of duplicate assets (replaced by today's winner, Z3) | {1} files |" -f
            'zonetool source trees', $archived)
    }
}

Say ("game: $game")
if ($Place)
{
    # Z3: all 4 zones are merged first (placement is a cross-zone decision), then the source trees
    # are populated, the winner's data is moved into the earliest zone, and only then built.
    $zonePartLists = @{}
    foreach ($zoneName in $Zone)
    {
        Say ("=== zone $zoneName ===")
        $zoneParts = New-Object System.Collections.Generic.List[object]
        foreach ($part in $PARTS[$zoneName])
        {
            $csv = if ($part.stage) { Stage-Source $part } else { Ensure-Dump $part.source -Force:$ForceDump }
            $zoneParts.Add((Write-Part $zoneName $part $csv))
        }
        Merge-Parts $zoneName $zoneParts | Out-Null
        $zonePartLists[$zoneName] = $zoneParts
    }
    $plan = Get-PlacementPlan $zonePartLists
    Set-PlacementRows $plan
    if (-not $NoBuild)
    {
        foreach ($zoneName in $Zone)
        {
            Copy-Source $zoneName $zonePartLists[$zoneName] | Out-Null
            Edit-PartSource $zoneName $zonePartLists[$zoneName]
            if ($UseTransients -and $zoneName -eq 'mwx_gameplay') { Install-TransientList }
        }
        Move-PlacementData $plan
        foreach ($zoneName in $Zone) { Build-Zone $zoneName }
    }
}
elseif ($DedupLeaves)
{
    # Z3c: all zones are merged first (the dedup is a cross-zone decision), then the leaf rows of
    # the later zones become references, then everything is copied and built.
    $zonePartLists = @{}
    foreach ($zoneName in $Zone)
    {
        Say ("=== zone $zoneName ===")
        $zoneParts = New-Object System.Collections.Generic.List[object]
        foreach ($part in $PARTS[$zoneName])
        {
            $csv = if ($part.stage) { Stage-Source $part } else { Ensure-Dump $part.source -Force:$ForceDump }
            $zoneParts.Add((Write-Part $zoneName $part $csv))
        }
        Merge-Parts $zoneName $zoneParts | Out-Null
        if ($UseTransients) { Add-TransientMaterials $zoneName }
        $zonePartLists[$zoneName] = $zoneParts
    }
    Set-LeafDedup $Zone
    if (-not $NoBuild)
    {
        foreach ($zoneName in $Zone)
        {
            Copy-Source $zoneName $zonePartLists[$zoneName] | Out-Null
            Edit-PartSource $zoneName $zonePartLists[$zoneName]
            if ($UseTransients -and $zoneName -eq 'mwx_gameplay') { Install-TransientList }
            Build-Zone $zoneName
        }
    }
}
else
{
    foreach ($zoneName in $Zone)
    {
        Say ("=== zone $zoneName ===")
        # not $parts: PowerShell variable names are case-insensitive and would shadow $PARTS
        $zoneParts = New-Object System.Collections.Generic.List[object]
        foreach ($part in $PARTS[$zoneName])
        {
            $csv = if ($part.stage) { Stage-Source $part } else { Ensure-Dump $part.source -Force:$ForceDump }
            $zoneParts.Add((Write-Part $zoneName $part $csv))
        }
        Merge-Parts $zoneName $zoneParts | Out-Null
        if ($UseTransients) { Add-TransientMaterials $zoneName }
        if ($NoBuild) { continue }
        Copy-Source $zoneName $zoneParts | Out-Null
        Edit-PartSource $zoneName $zoneParts
        if ($UseTransients -and $zoneName -eq 'mwx_gameplay') { Install-TransientList }
        Build-Zone $zoneName
    }
}

if ($UseTransients -and -not $DryRun)
{
    # verify the final state: each flagged def must exist in one of our zone trees and be true
    $missing = @()
    # a manifest source whose dump has no weapons\ (q20_stock: the MWR guns' own models) names stock
    # defs; those live in the game's zones with their stock transient flag, not in our trees
    $stockDefs = @{}
    if (-not $DryRun)
    {
        foreach ($prop in $manifest.defs.PSObject.Properties)
        {
            if (-not (Test-Path (Join-Path (Join-Path $dumpRoot $prop.Name) 'weapons'))) { foreach ($d in $prop.Value) { $stockDefs[$d] = $true } }
        }
    }
    foreach ($def in $TransientDefs)
    {
        if ($stockDefs.ContainsKey($def) -and -not (Get-ChildItem $zonetoolRoot -Directory | Where-Object { $_.Name -like 'mwx_*' -and (Test-Path (Join-Path $_.FullName ('weapons\' + $def + '.json'))) })) { continue }
        $files = @(Get-ChildItem $zonetoolRoot -Directory | Where-Object { $_.Name -like 'mwx_*' } | ForEach-Object {
            Get-ChildItem (Join-Path $_.FullName ('weapons\' + $def + '.json')) -ErrorAction SilentlyContinue })
        if ($files.Count -eq 0) { $missing += $def; continue }
        foreach ($f in $files)
        {
            if ((Get-Content $f.FullName -Raw) -notmatch '"hasTransientModels": true') { $missing += $def }
        }
    }
    if ($missing.Count -gt 0) { throw ("transient defs not flagged in any startup zone: " + ($missing -join ', ')) }
    Say ("transients: {0} def(s) carry hasTransientModels in the source trees" -f $TransientDefs.Count)
}

Say 'done'

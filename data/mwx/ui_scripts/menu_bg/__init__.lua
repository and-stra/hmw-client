-- MWX: the main menu background (N37) - DISABLED in N37b.
--
-- N37 played the stock MWR menu video (GAME\zone\menus_bg_comp2.bik) through a full-screen
-- LUI.UIImage with RegisterMaterial("cinematic"): the frames are a very bright smoke plate, so the
-- menu showed a blown-out white wall (reports\n37-final-menu-1.png). N37b tried the engine path the
-- attract screen uses (PersistentBackground.ChangeBackground(nil, "menus_bg_comp2", false)), which
-- leaves the frame black (that path only starts the attract video, startup\__init__.lua), and a
-- dimmed UIImage (alpha 0.35) which shows nothing after the attract video ends.
--
-- What the menu does have on its own: HMW's title UI (ui_scripts\mp\title) draws two animated smoke
-- and two splatter sprites from hmw_post_gfx (`h2_title_smoke_01/02`, `h2_title_splatter_01/02`).
-- Those materials do resolve at runtime (checked with `asset_exists` at the main menu: material and
-- image exist), so the miss lines in the hang dumps were a symptom of the hang, not a missing zone.
-- With the video gone the menu is the stock black background plus those moving smoke wisps.
--
-- Kept as a file (not deleted) so the deployed copy is overwritten with an inert chunk; the video
-- experiment can be resumed from git history if the look is wanted back.
if true then
    return
end
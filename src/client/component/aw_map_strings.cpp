#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "localized_strings.hpp"

// AW map names/descriptions (6 Dec). The AW usermaps' .arena files name localize keys
// (longname "MPUI_SPARK", description "MPUI_DESC_MAP_SPARK") that only exist in AW's own
// language zones, so the map list showed the raw keys. Values dumped from AW's eng_ui_mp with
// x64-zt (dumpasset localize <key>); the four DLC keys AW's base zones lack are filled by hand.
//
// MAPTEXT (21 Dec): every MPUI_DESC_MAP_* text is shortened to one line of stock-MWR length
// (<= 78 characters; HMW's own MW2/MW3 set runs 27-85). AW's official texts are 150-220
// characters, two to three lines in the private-match details window, where they ran into the
// game label under them - the label is shown again now (ui_scripts/aw_maps). MPUI_DESC_MAP_PERPLEX_1
// had no text (a placeholder) and is written here; the rest is AW's own wording, cut down.

namespace aw_map_strings
{
	namespace
	{
		const std::pair<const char*, const char*> strings[] =
		{
			{"MPUI_BLACKBOX", "Site 244"},
			{"MPUI_COMEBACK", "Comeback"},
			{"MPUI_DAM", "Atlas Gorge"},
			{"MPUI_DESC_MAP_BIGBEN2", "Cargo ship on the Thames. Ship fights, long dock sightlines."},
			{"MPUI_DESC_MAP_BLACKBOX", "Crashed space craft at Mt. Rushmore. Tight interiors, open flanks."},
			{"MPUI_DESC_MAP_COMEBACK", "Downtown Lagos. Hold the high ground on a circular map."},
			{"MPUI_DESC_MAP_DAM", "Hydroelectric dam. Open sightlines and close quarters combat."},
			{"MPUI_DESC_MAP_DETROIT", "Downtown Detroit. Open main street, safe outer lanes."},
			{"MPUI_DESC_MAP_FRACTURE", "Antarctic glacier dig site. Several mid to long range lanes."},
			{"MPUI_DESC_MAP_GREENBAND", "Highrise park in Seoul. Clean lanes and quick flanks."},
			{"MPUI_DESC_MAP_HIGHRISE2", "Rooftop office block by the Acropolis. Fast, open layout."},
			{"MPUI_DESC_MAP_INSTINCT", "Mining site in a stepped pyramid. Open terrain, contested center."},
			{"MPUI_DESC_MAP_KREMLIN", "Moscow citadel. Long central vantage and a mined side lane."},
			{"MPUI_DESC_MAP_LAB2", "Bioengineering facility in Monument Valley. Fast vertical fights."},
			{"MPUI_DESC_MAP_LAIR", "Ceremony hall above New Baghdad. Long perimeter sightlines."},
			{"MPUI_DESC_MAP_LASER2", "Air defense base. Quick flanks through a tight center."},
			{"MPUI_DESC_MAP_LEVITY", "Drone facility in the Icelandic highlands. Chaotic center hangar."},
			{"MPUI_DESC_MAP_LIBERTY", "Primate testing facility on Liberty Island. All weapon ranges."},
			{"MPUI_DESC_MAP_LOST", "Ruined fusion plant in the Gobi desert. Long range or tunnels."},
			{"MPUI_DESC_MAP_PRISON", "A rioted prison. Clear lanes for head-to-head combat."},
			{"MPUI_DESC_MAP_RECOVERY", "Observatory on a volcano rim. Fast fights, tight choke points."},
			{"MPUI_DESC_MAP_REFRACTION", "Space elevator platform. Long top deck, tight bottom deck."},
			{"MPUI_DESC_MAP_SECTOR17", "Atlas training compound in Denver. Fast exo movement."},
			{"MPUI_DESC_MAP_SEOUL2", "Rebuilt Seoul. Long street sightlines, tight center interiors."},
			{"MPUI_DESC_MAP_SOLAR", "Solar array near New Baghdad. Rooftop fights, mixed sightlines."},
			{"MPUI_DESC_MAP_SPARK", "Black market exoskeleton plant. Fast fights in a tight map."},
			{"MPUI_DESC_MAP_TERRACE", "Cliff tops of Santorini. Enclosed center, dynamic side lanes."},
			{"MPUI_DESC_MAP_TORQUED", "Ski resort in the Rockies. Contested overwatch and a carousel."},
			{"MPUI_DESC_MAP_URBAN", "Dallas mega structure. Close quarters free-for-all."},
			{"MPUI_DESC_MAP_VENUS", "Atlas retreat in the Guilin Mountains. Exo movement everywhere."},
			{"MPUI_DETROIT", "Detroit"},
			{"MPUI_FRACTURE", "Fracture"},
			{"MPUI_GREENBAND", "Greenband"},
			{"MPUI_HIGHRISE2", "Skyrise"},
			{"MPUI_INSTINCT", "Instinct"},
			{"MPUI_KREMLIN", "Kremlin"},
			{"MPUI_LAB2", "Bio Lab"},
			{"MPUI_LAIR", "Overload"},
			{"MPUI_LASER2", "Defender"},
			{"MPUI_LEVITY", "Horizon"},
			{"MPUI_LIBERTY", "Quarantine"},
			{"MPUI_LOST", "Core"},
			{"MPUI_PRISON", "Riot"},
			{"MPUI_RECOVERY", "Recovery"},
			{"MPUI_REFRACTION", "Ascend"},
			{"MPUI_SECTOR17", "Compound"},
			{"MPUI_SEOUL2", "Swarm"},
			{"MPUI_SOLAR", "Solar"},
			{"MPUI_SPARK", "Chop Shop"},
			{"MPUI_TERRACE", "Terrace"},
			{"MPUI_TORQUED", "Drift"},
			{"MPUI_URBAN", "Urban"},
			{"MPUI_VENUS", "Retreat"},
			{"MPUI_BIGBEN2", "Parliament"},
			{"MPUI_CLIMATE_3", "Climate"},
			{"MPUI_CLOWNTOWN3", "Sideshow"},
			{"MPUI_PERPLEX_1", "Perplex"},
			{"MPUI_DESC_MAP_CLIMATE_3", "Climate-controlled pod above the earth. Frantic gun battles."},
			{"MPUI_DESC_MAP_CLOWNTOWN3", "Abandoned motel under Devil's Tower. Tight clown inn fights."},
			{"MPUI_DESC_MAP_PERPLEX_1", "Multi-level apartment complex. Tight fights on every floor."},
			// the World at War ports: only the maps that fit the engine's arena table had a name in
			// CHANGE TEAM (mp_waw_nachtfeuer showed its load name); same names as ui_scripts/waw_maps
			{"MPUI_WAW_AIRFIELD", "Airfield"},
			{"MPUI_WAW_ASYLUM", "Asylum"},
			{"MPUI_WAW_BGATE", "Breach"},
			{"MPUI_WAW_CASTLE", "Castle"},
			{"MPUI_WAW_COURTYARD", "Courtyard"},
			{"MPUI_WAW_DOCKS", "Sub Pens"},
			{"MPUI_WAW_DOME", "Dome"},
			{"MPUI_WAW_DOWNFALL", "Downfall"},
			{"MPUI_WAW_DRUM", "Battery"},
			{"MPUI_WAW_HANGAR", "Hangar"},
			{"MPUI_WAW_KNEEDEEP", "Knee Deep"},
			{"MPUI_WAW_KWAI", "Banzai"},
			{"MPUI_WAW_MAKIN", "Makin"},
			{"MPUI_WAW_MAKIN_DAY", "Makin Day"},
			{"MPUI_WAW_NACHTFEUER", "Nightfire"},
			{"MPUI_WAW_OUTSKIRTS", "Outskirts"},
			{"MPUI_WAW_ROUNDHOUSE", "Roundhouse"},
			{"MPUI_WAW_SEELOW", "Seelow"},
			{"MPUI_WAW_SHRINE", "Cliffside"},
			{"MPUI_WAW_STALINGRAD", "Corrosion"},
			{"MPUI_WAW_SUBURBAN", "Upheaval"},
			{"MPUI_WAW_SUBWAY", "Station"},
			{"MPUI_WAW_VODKA", "Revolution"},
		};
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			for (const auto& [key, value] : strings)
			{
				localized_strings::override(key, value);

				// the in-match loading screen (HMW's mp\loadscreen) localizes "@" + ToUpperCase of the
				// ui_mapname dvar, i.e. the key MP_VENUS, not MPUI_VENUS (12 Dec, user): register the
				// raw-name key too so that screen shows the AW name instead of "MP_VENUS"
				const std::string_view name(key);
				if (name.starts_with("MPUI_") && !name.starts_with("MPUI_DESC"))
				{
					localized_strings::override("MP_" + std::string(name.substr(5)), value);
				}
			}
		}
	};
}

REGISTER_COMPONENT(aw_map_strings::component)
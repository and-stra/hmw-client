#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "localized_strings.hpp"

// AW map names/descriptions (6 Dec). The AW usermaps' .arena files name localize keys
// (longname "MPUI_SPARK", description "MPUI_DESC_MAP_SPARK") that only exist in AW's own
// language zones, so the map list showed the raw keys. Values dumped from AW's eng_ui_mp with
// x64-zt (dumpasset localize <key>); the four DLC keys AW's base zones lack are filled by hand.

namespace aw_map_strings
{
	namespace
	{
		const std::pair<const char*, const char*> strings[] =
		{
			{"MPUI_BLACKBOX", "Site 244"},
			{"MPUI_COMEBACK", "Comeback"},
			{"MPUI_DAM", "Atlas Gorge"},
			{"MPUI_DESC_MAP_BIGBEN2", "Military cargo ship docked on the River Thames, with a clear view of Westminster. Fast-paced gameplay on the ship, long range battles on the dock."},
			{"MPUI_DESC_MAP_BLACKBOX", "A crashed space craft at the base of Mt. Rushmore. Fight through the dangerous interiors of the space craft or use the organic environment to flank your enemies."},
			{"MPUI_DESC_MAP_COMEBACK", "Downtown Lagos. Maintain the high ground to dominate this circular map."},
			{"MPUI_DESC_MAP_DAM", "Atlas hydroelectric dam with a variety of open sightlines and close quarters combat."},
			{"MPUI_DESC_MAP_DETROIT", "Downtown Detroit. Progress quickly through the open main street or seek safety inside the buildings of the outer lanes."},
			{"MPUI_DESC_MAP_FRACTURE", "An Antarctic excavation site cradled on the shelf of a glacier. Flood lights, wind turbines, and solar panels separate large combat areas to offer several options for mid to long range engagements."},
			{"MPUI_DESC_MAP_GREENBAND", "A highrise park in Seoul, South Korea. Clean lanes and quick flanks make for great tactical combat."},
			{"MPUI_DESC_MAP_HIGHRISE2", "Rooftop office building next to the Greek Acropolis. Fast-paced with an open layout."},
			{"MPUI_DESC_MAP_INSTINCT", "A mining operation in a South American stepped pyramid. Open terrain and a contested center allow for fast action."},
			{"MPUI_DESC_MAP_KREMLIN", "The Russian Kremlin is a government citadel in the heart of Moscow. The long central vantage allows tactical overwatch for snipers and intense battles for sentry gunners. The side lanes are divided by a minefield, which alters the flow of battle during the game."},
			{"MPUI_DESC_MAP_LAB2", "Atlas modular bioengineering facility in the heart of Monument Valley. Its fast vertically oriented spaces enhance tactical combat."},
			{"MPUI_DESC_MAP_LAIR", "A lavish ceremony with a grand view of downtown New Baghdad. Long perimeter sightlines and decorative plasma lamps contribute to a tactical and electrifying atmosphere."},
			{"MPUI_DESC_MAP_LASER2", "Domestic air defense base centered around a directed energy anti-air weapon. Features a close quarter cut-through center allowing for quick flanks and a fast pace."},
			{"MPUI_DESC_MAP_LEVITY", "Atlas drone facility in the Icelandic Highlands. The chaotic center hangar is home to intense engagements."},
			{"MPUI_DESC_MAP_LIBERTY", "Located on Liberty Island and during the middle of an urban outbreak, the premises of the primate animal testing facility offers the perfect blend of gameplay for all types of weapons and player styles."},
			{"MPUI_DESC_MAP_LOST", "Ravaged ruins of a nuclear fusion plant in the Gobi desert. Take down enemies through the wreckage in long-range combat or get up-close and personal in the tunnels surrounding the central turbine."},
			{"MPUI_DESC_MAP_PRISON", "A rioted prison with clear lanes for head-to-head combat."},
			{"MPUI_DESC_MAP_RECOVERY", "Observatory straddling a volcano rim in Hawaii. Fast gameplay with dynamic choke points."},
			{"MPUI_DESC_MAP_REFRACTION", "Space elevator platform in the Gulf of Mexico. Long top deck sightlines countered with a close quarter bottom deck."},
			{"MPUI_DESC_MAP_SECTOR17", "Elite Atlas soldiers practice advanced exo maneuvers in Denver, Colorado at the Compound. The course is filled with fast-paced action that utilizes a soldier's exo movement skills to the fullest."},
			{"MPUI_DESC_MAP_SEOUL2", "Reconstruction is underway in Seoul, South Korea. Long sightlines along the streets with tight interiors cutting through the middle make for fast combat in this urban jungle."},
			{"MPUI_DESC_MAP_SOLAR", "Solar array near New Baghdad. Rooftop gameplay with mixed sightlines for diverse combat experiences."},
			{"MPUI_DESC_MAP_SPARK", "A black market exoskeleton industrial complex. Engage in fast-paced shootouts in this medium sized, symmetrical map."},
			{"MPUI_DESC_MAP_TERRACE", "Atop the picturesque cliff tops of Santorini, Greece. Dynamic lanes around an enclosed center allow for a great Exo experience."},
			{"MPUI_DESC_MAP_TORQUED", "An Idyllic ski resort high in the Rocky Mountains. Highly contested overwatch positions and a carousel delivering 360 degrees of carnage."},
			{"MPUI_DESC_MAP_URBAN", "Dallas Ward 3, a future mega structure, funneling players into a close-quarters free-for-all."},
			{"MPUI_DESC_MAP_VENUS", "Atlas retreat in the middle of the Guilin Mountains. Utilize your Exo suit to its fullest to flow throughout this map."},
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
			{"MPUI_DESC_MAP_CLIMATE_3", "A lush, climate-controlled pod high above the earth's surface. Stalk your opponents as you circle around the open arcs of the perimeter, or duck into the pod's watery interior for some more frantic gun battles."},
			{"MPUI_DESC_MAP_CLOWNTOWN3", "An abandoned motel in the shadow of Devil's Tower, Wyoming. Blast your way through the clown inn with close-quarters battles or use long-range site-lines from the mining facilities and natural terrain."},
			{"MPUI_DESC_MAP_PERPLEX_1", "Advanced Warfare DLC map (Ascendance)."},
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
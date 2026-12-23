#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"
#include "command.hpp"
#include "console.hpp"

// SIDE-FIX-4 (22 Dec 2026): read the loaded map's collision data (the clipmap / "cm") and report
// the leaf brush lists that point past the brush array. mp_cha_quad crashes at level start in
// 0x1404D2801 (dm and war): the brush trace walks a cLeafBrushNode_s leaf, takes its
// data.leaf.brushes[index] and reads brushes[index] / brushBounds[index] / brushContents[index]
// from the ClipInfo (database.hpp) - the crash dump had that index at 0x74C0 = 29888 and the read
// landed outside the brush array. This command prints the counts and the first offenders so the
// same table can be compared between maps (mp_cha_quad vs mp_raid) without guessing from the
// asset lists.
namespace clip_check
{
	namespace
	{
		// The ClipInfo the collision trace reads. Address from the 22 Dec crash dump:
		// 0x1404d26aa lea r13,[rip+0xa4a375f] -> 0x14a975e10, and the same value arrives as
		// [tracework + 0xb0] at 0x1404d26b5 before the trace reads +0x88 brushes, +0x90
		// brushBounds and +0x98 brushContents (assert_offsetof(ClipInfo, bCollisionData.brushes,
		// 136) = 0x88 in database.hpp). comWorld (0xA97C0E0, map_patches.cpp) sits in the same
		// static block, so the address is a normal engine global.
		game::symbol<game::ClipInfo> clip_info{0xA975E10};

		bool plausible(const int count)
		{
			return count >= 0 && count < 2000000;
		}

		bool looks_loaded()
		{
			return plausible(clip_info->planeCount)
				&& plausible(clip_info->numMaterials)
				&& plausible(static_cast<int>(clip_info->bCollisionTree.leafbrushNodesCount))
				&& plausible(static_cast<int>(clip_info->bCollisionData.numBrushes))
				&& clip_info->bCollisionTree.leafbrushNodes != nullptr
				&& clip_info->bCollisionData.brushes != nullptr;
		}

		void check()
		{
			if (!looks_loaded())
			{
				console::info("[clip] no clip info loaded (frontend, or the map is not in game)\n");
				return;
			}

			const auto& info = *clip_info;
			const auto num_brushes = static_cast<int>(info.bCollisionData.numBrushes);

			console::info("[clip] planes=%d materials=%u leafbrushNodes=%u leafbrushes=%u "
				"brushSides=%u brushEdges=%u brushes=%u\n",
				info.planeCount, info.numMaterials, info.bCollisionTree.leafbrushNodesCount,
				info.bCollisionTree.numLeafBrushes, info.bCollisionData.numBrushSides,
				info.bCollisionData.numBrushEdges, info.bCollisionData.numBrushes);

			unsigned leaves = 0;
			unsigned entries = 0;
			unsigned out_of_range = 0;
			unsigned bad_children = 0;
			int max_index = -1;
			const auto node_count = info.bCollisionTree.leafbrushNodesCount;

			for (unsigned i = 0; i < node_count; ++i)
			{
				const auto& node = info.bCollisionTree.leafbrushNodes[i];
				if (node.leafBrushCount <= 0)
				{
					// internal node: the walk goes to node + data.children.childOffset[side]
					// (0x1404d2d57), so an offset past the array makes it read a foreign node
					for (int side = 0; side < 2; ++side)
					{
						const auto child = i + node.data.children.childOffset[side];
						if (child >= node_count)
						{
							if (bad_children < 8)
							{
								console::info("[clip] node %u (axis %u, contents %d): child %d -> node %u "
									">= leafbrushNodes %u\n",
									i, node.axis, node.contents, side, child, node_count);
							}
							++bad_children;
						}
					}
					continue;
				}

				++leaves;

				if (!node.data.leaf.brushes)
				{
					console::info("[clip] node %u: leafBrushCount=%d but no list\n", i,
						static_cast<int>(node.leafBrushCount));
					continue;
				}

				for (int k = 0; k < node.leafBrushCount; ++k)
				{
					const auto index = static_cast<int>(node.data.leaf.brushes[k]);
					++entries;
					if (index > max_index)
					{
						max_index = index;
					}
					if (index >= num_brushes)
					{
						if (out_of_range < 8)
						{
							console::info("[clip] node %u (axis %u, contents %d, count %d) entry %d: "
								"brush index %d >= brushes %d\n",
								i, node.axis, node.contents, static_cast<int>(node.leafBrushCount), k,
								index, num_brushes);
						}
						++out_of_range;
					}
				}
			}

			console::info("[clip] leaves=%u leafBrushEntries=%u outOfRange=%u badChildren=%u maxIndex=%d\n",
				leaves, entries, out_of_range, bad_children, max_index);
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (game::environment::is_dedi())
			{
				return;
			}

			command::add("mwx_clipcheck", check);
		}
	};
}

REGISTER_COMPONENT(clip_check::component)

#include <std_include.hpp>

#include "console.hpp"
#include "era_tables.hpp"
#include "stock_weapons.hpp"

#include <utils/io.hpp>
#include <utils/memory.hpp>
#include <utils/nt.hpp>
#include <utils/string.hpp>

#include <map>
#include <mutex>

namespace era_tables
{
	namespace
	{
		std::mutex mutex;
		std::map<std::string, game::StringTable*> tables; // never freed: the engine keeps pointers
		utils::memory::allocator allocator;

		game::StringTable* build(const std::string& path, const std::string& name,
			const stock_weapons::hash_fn hash)
		{
			std::string data;
			if (!utils::io::file_exists(path) || !utils::io::read_file(path, &data))
			{
				return nullptr;
			}

			// the dumps have no quoted cells
			std::vector<std::vector<std::string>> rows;
			size_t columns = 0;
			for (auto& line : utils::string::split(data, '\n'))
			{
				if (!line.empty() && line.back() == '\r')
				{
					line.pop_back();
				}

				std::vector<std::string> cells;
				size_t start = 0;
				for (;;)
				{
					const auto end = line.find(',', start);
					cells.emplace_back(line.substr(start, end == std::string::npos ? end : end - start));
					if (end == std::string::npos)
					{
						break;
					}
					start = end + 1;
				}
				columns = std::max(columns, cells.size());
				rows.emplace_back(std::move(cells));
			}

			while (!rows.empty() && rows.back().size() == 1 && rows.back()[0].empty())
			{
				rows.pop_back();
			}

			if (rows.empty())
			{
				return nullptr;
			}

			auto* table = allocator.allocate<game::StringTable>();
			table->name = allocator.duplicate_string(name);
			table->columnCount = static_cast<int>(columns);
			table->rowCount = static_cast<int>(rows.size());
			table->values = allocator.allocate_array<game::StringTableCell>(columns * rows.size());

			const auto* empty = allocator.duplicate_string("");
			for (size_t r = 0; r < rows.size(); ++r)
			{
				for (size_t c = 0; c < columns; ++c)
				{
					const auto text = c < rows[r].size() ? rows[r][c] : std::string{};
					auto& cell = table->values[r * columns + c];
					cell.string = text.empty() ? empty : allocator.duplicate_string(text);
					cell.hash = static_cast<int>(hash(cell.string));
				}
			}

			return table;
		}
	}

	game::StringTable* find(const std::string& era, const std::string& name, const game::StringTable* like)
	{
		const auto key = era + "/" + name;
		const std::lock_guard _(mutex);

		if (const auto it = tables.find(key); it != tables.end())
		{
			return it->second;
		}

		const auto hash = like ? stock_weapons::find_hash(like) : nullptr;
		if (!hash)
		{
			return nullptr; // not cached: the next lookup may know the hash
		}

		static const auto folder = (utils::nt::library{}.get_folder() / "mwx" / "eras").string();
		auto* table = build(folder + "/" + key, name, hash);
		tables[key] = table;
		if (table)
		{
			console::info("[era] table \"%s\": %i rows, %i columns from the era's own file\n", key.c_str(),
				table->rowCount, table->columnCount);
		}
		return table;
	}
}

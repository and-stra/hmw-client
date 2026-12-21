#pragma once

#include "game/scripting/array.hpp"
#include "game/scripting/execution.hpp"
#include "game/scripting/function.hpp"

namespace gsc
{
	class function_args
	{
	public:
		function_args(std::vector<scripting::script_value>);

		unsigned int size() const;
		std::vector<scripting::script_value> get_raw() const;
		scripting::value_wrap get(const int index) const;

		scripting::value_wrap operator[](const int index) const
		{
			return this->get(index);
		}
	private:
		std::vector<scripting::script_value> values_;
	};

	using builtin_function = void(*)();
	using builtin_method = void(*)(game::scr_entref_t);

	using script_function = std::function<scripting::script_value(const function_args&)>;
	using script_method = std::function<scripting::script_value(const game::scr_entref_t, const function_args&)>;

	extern builtin_function func_table[0x1000];
	extern builtin_method meth_table[0x1000];

	extern const game::dvar_t* developer_script;

	void scr_error(const char* error, const bool force_print = false);

	namespace function
	{
		void add(const std::string& name, script_function function);
	}

	namespace method
	{
		void add(const std::string& name, script_method function);

		// call before a builtin method runs: return true to skip the call for this entity
		// (the builtin then behaves as if it did nothing and returned nothing)
		using method_filter = std::function<bool(game::scr_entref_t)>;
		void add_filter(const std::string& name, method_filter filter);
	}
}
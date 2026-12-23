#include <xsk/stdinc.hpp>
#include <xsk/gsc/engine/h1.hpp>
#include <fstream>
#include <sstream>
#include <iostream>
static std::string root;
static std::vector<std::uint8_t> readf(const std::string& p){ std::ifstream f(p, std::ios::binary); if(!f) throw std::runtime_error("cannot open " + p); std::stringstream s; s<<f.rdbuf(); auto t=s.str(); return {t.begin(),t.end()}; }
int main(int argc, char** argv){
  if(argc<3){ std::cerr<<"usage: gsct <file.gsc> <include root>\n"; return 2; }
  root=argv[2];
  xsk::gsc::h1::context ctx;
  ctx.init(xsk::gsc::build::prod, [](std::string const& name)->std::pair<xsk::gsc::buffer,std::vector<std::uint8_t>>{
    auto n=name; for(auto& c:n) if(c=='\\') c='/';
    return {{}, readf(root + "/" + n + ".gsc")};
  });
  // MWX/HMW client GSC extensions (src/client/component/gsc + component/debug_api), unknown to the
  // stock H1 tables. Kept in sync with tools\gsc-check\client-builtins.txt (check-calls.py --list
  // reads the same function::add/method::add calls); the check-all gate fails when they drift.
  static const char* ext_funcs[] = { "array", "assert", "assertex", "copyfolder", "createdirectory", "directoryexists",
    "directoryisempty", "executecommand", "fileexists", "filesize", "getfunction", "isusingmatchrulesdata", "jsonparse",
    "jsonprint", "jsonserialize", "listfiles", "logprint", "map", "mwx_event", "mwx_func", "mwx_movespeedscale",
    "mwx_result", "mwx_test_log", "onplayersay", "print", "println", "readfile",
    "removefile", "replacefunc", "say", "setslowmotion", "toupper", "type", "typeof", "va", "writefile" };
  static const char* ext_meths[] = { "force_play_weap_anim", "tell" };
  std::uint16_t id = 0x7000;
  for (auto f : ext_funcs) if (!ctx.func_exists(f)) ctx.func_add(f, id++);
  for (auto m : ext_meths) if (!ctx.meth_exists(m)) ctx.meth_add(m, id++);
  try {
    auto data=readf(argv[1]);
    auto assembly=ctx.compiler().compile(argv[1], data);
    auto [bytecode, stack]=ctx.assembler().assemble(*assembly);
    std::cout<<"OK: bytecode "<<bytecode.size<<" bytes, stack "<<stack.size<<" bytes\n";
  } catch(std::exception const& e){ std::cerr<<"ERROR: "<<e.what()<<"\n"; return 1; }
  return 0;
}

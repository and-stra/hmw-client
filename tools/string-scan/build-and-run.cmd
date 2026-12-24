@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul 2>&1 && cl /nologo /std:c++20 /EHsc /I F:\hmw-client-fix-match\src\client\component\gsc test-scan.cpp /Fe:test-scan.exe && test-scan.exe


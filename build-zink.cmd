@echo off
setlocal enabledelayedexpansion

set MESA_VERSION=26.3.1
set MESA_SHA256=4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961

set LLVM_VERSION=23.1.5
set LLVM_SHA256=fb50b1eac93ddeb3aa8dab4cfe324dff74f4a9c2bdee6160c9e36188f8d06a6e
set LLVM_RELEASE=https://discourse.llvm.org/t/llvm-23-1-5-released/92716

>nul find "'%LLVM_VERSION%'" meson\meson.llvm.build || (
  echo llvm version in meson.llvm.build does not match expected %LLVM_VERSION% value^^!
  exit /b 1
)

rem *** architectures ***

if "%PROCESSOR_ARCHITECTURE%" equ "x86" (
  set HOST_ARCH=x86
) else if "%PROCESSOR_ARCHITECTURE%" equ "AMD64" (
  set HOST_ARCH=x64
) else if "%PROCESSOR_ARCHITECTURE%" equ "ARM64" (
  set HOST_ARCH=arm64
) else (
  echo Unknown host architecture^^!
  exit /b 1
)

if "%1" neq "" (
  set MESA_ARCH=%1
) else (
  set MESA_ARCH=%HOST_ARCH%
)

if "%MESA_ARCH%" equ "x86" (
  set TARGET_ARCH=x86
  set LLVM_TARGETS_TO_BUILD=X86
  set TARGET_ARCH_NAME=i686
) else if "%MESA_ARCH%" equ "x64" (
  set TARGET_ARCH=x64
  set LLVM_TARGETS_TO_BUILD=X86
  set TARGET_ARCH_NAME=x86_64
) else if "%MESA_ARCH%" equ "arm64" (
  set TARGET_ARCH=arm64
  set LLVM_TARGETS_TO_BUILD=AArch64
  set TARGET_ARCH_NAME=aarch64
) else (
  echo Unknown "%MESA_ARCH%" build architecture^^!
  exit /b 1
)

set MESON_CROSS=--cross-file "%CD%\meson\meson-%MESA_ARCH%.txt"
if "%MESA_ARCH%" equ "x86" (
  set MESON_CROSS=%MESON_CROSS% -Dmin-windows-version=7
)

set PATH=%CD%\llvm-%MESA_ARCH%\bin;%CD%\winflexbison;%PATH%

rem *** check dependencies ***

where /q git.exe    || echo ERROR: "git.exe" not found    && exit /b 1
where /q curl.exe   || echo ERROR: "curl.exe" not found   && exit /b 1
where /q tar.exe    || echo ERROR: "tar.exe" not found    && exit /b 1
where /q cmake.exe  || echo ERROR: "cmake.exe" not found  && exit /b 1
where /q python.exe || echo ERROR: "python.exe" not found && exit /b 1
where /q pip.exe    || echo ERROR: "pip.exe" not found    && exit /b 1

where /q meson.exe || pip install meson || exit /b 1

python.exe -c "import packaging" 2>nul || pip.exe install packaging || exit /b 1
python.exe -c "import mako"      2>nul || pip.exe install mako      || exit /b 1
python.exe -c "import yaml"      2>nul || pip.exe install pyyaml    || exit /b 1

if "%GITHUB_WORKFLOW%" neq "" (
  if exist "%ProgramFiles%\7-Zip\7z.exe" (
    set SZIP="%ProgramFiles%\7-Zip\7z.exe"
  ) else (
    where /q 7za.exe || (
      echo ERROR: 7-Zip installation or "7za.exe" not found^^!
      exit /b 1
    )
    set SZIP=7za.exe
  )
)

where /q ninja.exe || (
  if "%HOST_ARCH%" equ "x86" (
    echo Sorry, ninja binary is not available on 32-bit windows anymore^^!
    exit /b 1
  ) else if "%HOST_ARCH%" equ "x64" (
    curl.exe -sfLO https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-win.zip || exit /b 1
  ) else if "%HOST_ARCH%" equ "arm64" (
    curl.exe -sfLo ninja-win.zip https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-winarm64.zip || exit /b 1
  )
  tar.exe -xf ninja-win.zip || exit /b 1
  del ninja-win.zip 1>nul 2>nul
)

if not exist winflexbison (
  echo Downloading win_flex_bison
  mkdir winflexbison
  pushd winflexbison
  rem 2.5.25 is buggy when running parallel make, see: https://github.com/lexxmark/winflexbison/issues/86
  curl.exe -sfL -o win_flex_bison.zip https://github.com/lexxmark/winflexbison/releases/download/v2.5.24/win_flex_bison-2.5.24.zip || exit /b 1
  tar.exe -xf win_flex_bison.zip || exit /b 1
  del win_flex_bison.zip 1>nul 2>nul
  popd
)

rem *** find Visual Studio ***

set VSCMD_SKIP_SENDTELEMETRY=1
if "%VS%" equ "" (
  for /f "tokens=*" %%i in ('"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.VisualStudio.Workload.NativeDesktop -property installationPath') do set VS=%%i
)
if "!VS!" equ "" (
  echo ERROR: Visual Studio installation not found^^!
  exit /b 1
)

rem *** extra libs ***

set LINK=version.lib ntdll.lib

rem *** download mesa source ***

rd /s /q mesa-%MESA_VERSION% 1>nul 2>nul

call :get "https://archive.mesa3d.org/mesa-%MESA_VERSION%.tar.xz" "mesa-%MESA_VERSION%" "%MESA_SHA256%" || exit /b 1

rem *** clang-cl / lld-link discovery (VS "C++ Clang tools for Windows") ***

where /q clang-cl.exe
if errorlevel 1 (
  set CLANG_DIR=
  for /d %%d in ("%VS%\VC\Tools\Llvm\*") do if not defined CLANG_DIR if exist "%%d\bin\clang-cl.exe" set "CLANG_DIR=%%d\bin"
  if not defined CLANG_DIR (
    echo ERROR: clang-cl.exe not found, install the "C++ Clang tools for Windows" component
    goto :fail
  )
  set "PATH=!CLANG_DIR!;!PATH!"
  echo Using clang-cl from !CLANG_DIR!
)
where /q lld-link.exe
if errorlevel 1 echo WARNING: lld-link.exe not found, link.exe is likely used instead

rem *** dependencies ***

where /q git.exe    || echo ERROR: "git.exe" not found    && exit /b 1
where /q curl.exe   || echo ERROR: "curl.exe" not found   && exit /b 1
where /q tar.exe    || echo ERROR: "tar.exe" not found    && exit /b 1
where /q cmake.exe  || echo ERROR: "cmake.exe" not found  && exit /b 1
where /q python.exe || echo ERROR: "python.exe" not found && exit /b 1
where /q pip.exe    || echo ERROR: "pip.exe" not found    && exit /b 1

where /q meson.exe || pip install meson || exit /b 1

python.exe -c "import packaging" 2>nul || pip.exe install packaging || exit /b 1
python.exe -c "import mako"      2>nul || pip.exe install mako      || exit /b 1
python.exe -c "import yaml"      2>nul || pip.exe install pyyaml    || exit /b 1

if not defined VULKAN_SDK if exist "%CD%\vulkan\NUL" set "VULKAN_SDK=%CD%\vulkan"
if defined VULKAN_SDK set "PATH=%VULKAN_SDK%\bin;%PATH%"
if not defined VULKAN_SDK echo WARNING: VULKAN_SDK not set, zink configure may not find the vulkan loader

if "%GITHUB_WORKFLOW%" neq "" (
  if exist "%ProgramFiles%\7-Zip\7z.exe" (
    set SZIP="%ProgramFiles%\7-Zip\7z.exe"
  ) else (
    where /q 7za.exe || (
      echo ERROR: 7-Zip installation or "7za.exe" not found^^!
      exit /b 1
    )
    set SZIP=7za.exe
  )
)

where /q ninja.exe || (
  if "%HOST_ARCH%" equ "x86" (
    echo Sorry, ninja binary is not available on 32-bit windows anymore^^!
    exit /b 1
  ) else if "%HOST_ARCH%" equ "x64" (
    curl.exe -sfLO https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-win.zip || exit /b 1
  ) else if "%HOST_ARCH%" equ "arm64" (
    curl.exe -sfLo ninja-win.zip https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-winarm64.zip || exit /b 1
  )
  tar.exe -xf ninja-win.zip || exit /b 1
  del ninja-win.zip 1>nul 2>nul
)

if not exist winflexbison (
  echo Downloading win_flex_bison
  mkdir winflexbison
  pushd winflexbison
  rem 2.5.25 is buggy when running parallel make, see: https://github.com/lexxmark/winflexbison/issues/86
  curl.exe -sfL -o win_flex_bison.zip https://github.com/lexxmark/winflexbison/releases/download/v2.5.24/win_flex_bison-2.5.24.zip || exit /b 1
  tar.exe -xf win_flex_bison.zip || exit /b 1
  del win_flex_bison.zip 1>nul 2>nul
  popd
)


rem *** download mesa source ***

rd /s /q mesa-%MESA_VERSION% 1>nul 2>nul

call :get "https://archive.mesa3d.org/mesa-%MESA_VERSION%.tar.xz" "mesa-%MESA_VERSION%" "%MESA_SHA256%" || exit /b 1

rem *** patches needed by the zink target only ***

git.exe apply --directory=mesa-%MESA_VERSION% patches/gallium-use-tex-cache.patch     || exit /b 1
git.exe apply --directory=mesa-%MESA_VERSION% patches/gallium-static-build.patch      || exit /b 1
git.exe apply --directory=mesa-%MESA_VERSION% patches/zink-static-build.patch || exit /b 1
git.exe apply --directory=mesa-%MESA_VERSION% patches/zink-swapchain-fix.patch || exit /b 1

rem *** build ***

rd /s /q mesa-build-%MESA_ARCH% 1>nul 2>nul
meson.exe setup ^
  mesa-build-%MESA_ARCH% ^
  mesa-%MESA_VERSION% ^
  --prefix="%CD%\mesa-zink-%MESA_ARCH%" ^
  --default-library=static ^
  --buildtype=release ^
  -Doptimization=3 ^
  -Db_ndebug=true ^
  -Db_vscrt=md ^
  -Dwerror=false ^
  -Dllvm=disabled ^
  -Dplatforms=windows ^
  -Dvideo-codecs= ^
  -Dgallium-drivers=zink ^
  -Dvulkan-drivers= ^
  -Degl=enabled ^
  -Dgles1=enabled ^
  -Dgles2=enabled ^
  -Dc_args="-Gy" ^
  -Dcpp_args="-Gy" ^
  -Db_lto=thin ^
  -Db_lto_mode=thin ^
  %MESON_CROSS% || exit /b 1

ninja.exe -C mesa-build-%MESA_ARCH% install || exit /b 1

rem *** done ***

if "%GITHUB_WORKFLOW%" neq "" (
  @REM  mkdir archive-llvmpipe-%MESA_ARCH%
  @REM  pushd archive-llvmpipe-%MESA_ARCH%
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\opengl32.dll     .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\libEGL.dll       .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\lib\libEGL.lib       .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\libGLESv1_CM.dll .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\lib\libGLESv1_CM.lib .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\libGLESv2.dll    .           || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\lib\libGLESv2.lib    .           || exit /b 1
  @REM  %SZIP% a -mx=9 -mqs=on ..\mesa-llvmpipe-%MESA_ARCH%-%MESA_VERSION%.7z || exit /b 1
  @REM  popd

  @REM  mkdir archive-lavapipe-%MESA_ARCH%
  @REM  pushd archive-lavapipe-%MESA_ARCH%
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\vulkan_lvp.dll                  . || exit /b 1
  @REM  copy /y ..\mesa-llvmpipe-%MESA_ARCH%\bin\lvp_icd.%TARGET_ARCH_NAME%.json . || exit /b 1
  @REM  %SZIP% a -mx=9 -mqs=on ..\mesa-lavapipe-%MESA_ARCH%-%MESA_VERSION%.7z      || exit /b 1
  @REM  popd

  @REM  mkdir archive-d3d12-%MESA_ARCH%
  @REM  pushd archive-d3d12-%MESA_ARCH%
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\opengl32.dll     .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\libEGL.dll       .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\lib\libEGL.lib       .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\libGLESv1_CM.dll .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\lib\libGLESv1_CM.lib .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\libGLESv2.dll    .           || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\lib\libGLESv2.lib    .           || exit /b 1
  @REM  %SZIP% a -mx=9 -mqs=on ..\mesa-d3d12-%MESA_ARCH%-%MESA_VERSION%.7z || exit /b 1
  @REM  popd

  mkdir archive-zink-%MESA_ARCH%
  pushd archive-zink-%MESA_ARCH%
  copy /y ..\mesa-zink-%MESA_ARCH%\bin\opengl32.dll     .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\bin\libEGL.dll       .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\lib\libEGL.lib       .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\bin\libGLESv1_CM.dll .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\lib\libGLESv1_CM.lib .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\bin\libGLESv2.dll    .           || exit /b 1
  copy /y ..\mesa-zink-%MESA_ARCH%\lib\libGLESv2.lib    .           || exit /b 1
  %SZIP% a -mx=9 -mqs=on ..\mesa-zink-%MESA_ARCH%-%MESA_VERSION%.7z || exit /b 1
  popd

  @REM  mkdir archive-dzn-%MESA_ARCH%
  @REM  pushd archive-dzn-%MESA_ARCH%
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\vulkan_dzn.dll                  . || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\dzn_icd.%TARGET_ARCH_NAME%.json . || exit /b 1
  @REM  %SZIP% a -mx=9 -mqs=on ..\mesa-dzn-%MESA_ARCH%-%MESA_VERSION%.7z        || exit /b 1
  @REM  popd

  @REM  mkdir archive-mft-%MESA_ARCH%
  @REM  pushd archive-mft-%MESA_ARCH%
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\msh264enchmft.dll          . || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\msh265enchmft.dll          . || exit /b 1
  @REM  copy /y ..\mesa-d3d12-%MESA_ARCH%\bin\msav1enchmft.dll           . || exit /b 1
  @REM  %SZIP% a -mx=9 -mqs=on ..\mesa-mft-%MESA_ARCH%-%MESA_VERSION%.7z   || exit /b 1
  @REM  popd

  echo MESA_VERSION=%MESA_VERSION%>>"%GITHUB_OUTPUT%"
  echo LLVM_VERSION=%LLVM_VERSION%>>"%GITHUB_OUTPUT%"
  echo LLVM_RELEASE=%LLVM_RELEASE%>>"%GITHUB_OUTPUT%"
)

echo Done^^!

goto :eof


:get
rem arguments <url> <folder> <sha256>
set URL=%~1
set FILENAME=%~nx1
set FOLDER=%~2
set SHA256=%~3

if exist "%FOLDER%" goto :eof

if not exist "%FILENAME%" (
  echo Downloading %FILENAME%
  curl.exe -sfLo "%FILENAME%" "%URL%" || exit /b 1
)

echo Checking %FILENAME% sha256
for /f "tokens=*" %%s in ('certutil.exe -hashfile "%FILENAME%" sha256 ^| findstr /v hash') do (
  if "%%s" neq "%SHA256%" (
    echo SHA256 hash mismatch for %FILENAME%
    echo Expected: %SHA256%
    echo Actual:   %%s
    exit /b 1
  )
)

echo Unpacking %FILENAME%
tar.exe -xf "%FILENAME%" || exit /b 1

goto :eof

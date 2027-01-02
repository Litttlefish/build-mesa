@echo off
setlocal enabledelayedexpansion

rem =====================================================================
rem  build-zink-mingw.cmd - zink-only build with llvm-mingw (experiment)
rem
rem  usage :  build-zink-mingw.cmd
rem
rem  env   :  MINGW_ROOT   llvm-mingw install root, default E:\llvm-mingw
rem           ZINK_ARCH    x64 (default) or x86
rem           ZINK_FLAVOR  sse2 (default) or avx2 (Haswell level)
rem
rem  output:  dist-zink-mingw-<flavor>-<arch>\*.dll   (dll only, no .lib)
rem
rem  Put this file in the build-mesa repo root, next to build.cmd and
rem  patches\.
rem =====================================================================

pushd "%~dp0" || exit /b 1

set MESA_VERSION=main
@REM set MESA_SHA256=-

set PATH=E:\llvm-mingw\bin;%CD%\winflexbison;%PATH%

set MINGW_ROOT=%MINGW_ROOT%
if "%MINGW_ROOT%"=="" set MINGW_ROOT=E:\llvm-mingw

set ARCH=%ZINK_ARCH%
if "%ARCH%"=="" set ARCH=x64
if /i "%ARCH%"=="x64" (
  set CROSS_FILE=meson\meson-mingw-x64.txt
  set ARCH_CC=x86_64-w64-mingw32-clang
) else if /i "%ARCH%"=="x86" (
  set CROSS_FILE=meson\meson-mingw-x86.txt
  set ARCH_CC=i686-w64-mingw32-clang
) else (
  echo ERROR: unknown ZINK_ARCH "%ARCH%", use x64 or x86
  exit /b 1
)

if not exist "%MINGW_ROOT%\bin\%ARCH_CC%.exe" (
  echo ERROR: %ARCH_CC% not found under "%MINGW_ROOT%"
  exit /b 1
)
set PATH=%MINGW_ROOT%\bin;%PATH%

call :mold || exit /b 1

set FLAVOR=%ZINK_FLAVOR%
if "%FLAVOR%"=="" set FLAVOR=sse2
set SRC=mesa-main
set BUILD=mesa-build-mingw-%FLAVOR%-%ARCH%
set PREFIX=%CD%\mesa-zink-mingw-%FLAVOR%-%ARCH%
set DIST=%CD%\dist-zink-mingw-%FLAVOR%-%ARCH%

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

if not exist "%SRC%\NUL" call :fetch_mesa || exit /b 1

rem  Source patches, compiler independent.  Re-applying to an already patched
rem  tree is a no-op.
call :apply patches\mesa-main\00-gallium-static-build.patch    || exit /b 1
call :apply patches\mesa-main\00-zink-static-build.patch       || exit /b 1
call :apply patches\mesa-main\00-zink-swapchain-fix.patch      || exit /b 1
call :apply patches\mesa-main\00-windows-shader-cache-db.patch      || exit /b 1
call :apply patches\mesa-main\02-wgl-no-error.patch || exit /b 1
call :apply patches\mesa-main\03-wgl-kopper-loader-info.patch || exit /b 1
call :apply patches\mesa-main\04-wgl-framechanged.patch || exit /b 1
call :apply patches\mesa-main\05-util-futex-timeout.patch || exit /b 1
call :apply patches\mesa-main\06-zink-cache-key-build-id.patch || exit /b 1
call :apply patches\mesa-main\07-zink-vblank-present.patch || exit /b 1
call :apply patches\mesa-main\09-zink-present-mode-env.patch || exit /b 1
call :apply patches\mesa-main\08-util-thread-names.patch || exit /b 1
call :apply patches\mesa-main\10-win-thread-priorities.patch || exit /b 1
call :apply patches\mesa-main\experiment-zink-fence-poll-no-flush.patch || exit /b 1
call :apply patches\mesa-main\experiment-zink-subdata-cmd-update.patch || exit /b 1
call :apply patches\mesa-main\13-zink-avoid-texel-buffer-sso.patch || exit /b 1
call :apply patches\mesa-main\experiment-zink-update-barriers-batch.patch || exit /b 1
call :apply patches\mesa-main\14-zink-lazy-fence-tc-sync.patch || exit /b 1
call :apply patches\mesa-main\15-zink-inline-idle-flush.patch || exit /b 1
call :apply patches\mesa-main\16-zink-fence-lazy-sync-fix.patch || exit /b 1
call :apply patches\mesa-main\17-zink-second-batch-tweaks.patch || exit /b 1
call :apply patches\mesa-main\18-wgl-zink-async-end-of-frame.patch || exit /b 1
call :apply patches\mesa-main\19-wgl-single-glthread-finish.patch || exit /b 1
call :apply patches\mesa-main\20-zink-mailbox-present-mode.patch || exit /b 1
call :apply patches\mesa-main\21-util-highres-sleep.patch || exit /b 1
@REM call :apply patches\mesa-main\experiment-zink-function-barrier-batch.patch || exit /b 1

rd /s /q "%BUILD%" 1>nul 2>nul

rem  min-windows-version=8 selects mesa's native futex (WaitOnAddress).  With
rem  llvm-mingw both halves of that work without extra flags: the declarations
rem  in include\synchapi.h are unconditional, and lib\libsynchronization.a
rem  exists for x86_64 and i686 alike.
if /i "%FLAVOR%"=="avx2" (
  meson.exe setup ^
    "%BUILD%" ^
    "%SRC%" ^
    --cross-file "%CROSS_FILE%" ^
    --prefix="%PREFIX%" ^
    --default-library=static ^
    --buildtype=release ^
    --prefer-static ^
    -Doptimization=3 ^
    -Db_ndebug=true ^
    -Dllvm=disabled ^
    -Dplatforms=windows ^
    -Dvideo-codecs= ^
    -Dgallium-drivers=zink ^
    -Dvulkan-drivers= ^
    -Degl=disabled ^
    -Dgles1=disabled ^
    -Dgles2=disabled ^
    -Dshader-cache=enabled ^
    -Dzstd=enabled ^
    -Dc_args="-march=x86-64-v3 -std=c23 -flto=thin -ffunction-sections -fdata-sections -fomit-frame-pointer -ffp-contract=fast -fms-extensions" ^
    -Dcpp_args="-march=x86-64-v3 -std=c++23 -flto=thin -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -fno-rtti -ffp-contract=fast -fms-extensions" ^
    -Dc_link_args="-flto=thin -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -s" ^
    -Dcpp_link_args="-flto=thin -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -s" ^
    -Dmin-windows-version=8 || exit /b 1
) else (
  meson.exe setup ^
    "%BUILD%" ^
    "%SRC%" ^
    --cross-file "%CROSS_FILE%" ^
    --prefix="%PREFIX%" ^
    --default-library=static ^
    --buildtype=release ^
    --prefer-static ^
    -Doptimization=3 ^
    -Db_ndebug=true ^
    -Dllvm=disabled ^
    -Dplatforms=windows ^
    -Dvideo-codecs= ^
    -Dgallium-drivers=zink ^
    -Dvulkan-drivers= ^
    -Degl=disabled ^
    -Dgles1=disabled ^
    -Dgles2=disabled ^
    -Dshader-cache=enabled ^
    -Dzstd=enabled ^
    -Dc_args="-march=x86-64-v2 -std=c23 -flto=thin -ffunction-sections -fdata-sections -fomit-frame-pointer -ffp-contract=fast -fms-extensions" ^
    -Dcpp_args="-march=x86-64-v2 -std=c++23 -flto=thin -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -ffp-contract=fast -fno-rtti -fms-extensions" ^
    -Dc_link_args="-flto=thin -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -s" ^
    -Dcpp_link_args="-flto=thin -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -s" ^
    -Dmin-windows-version=8 || exit /b 1
)

  

ninja.exe -C "%BUILD%" install || exit /b 1

rem  dll only: the import libraries that meson also installs are not shipped
rem  (mingw's 32-bit ones are broken upstream anyway)
if exist "%DIST%" rd /s /q "%DIST%" 1>nul 2>nul
mkdir "%DIST%" || exit /b 1
xcopy /y "%PREFIX%\bin\*.dll" "%DIST%\" >nul || exit /b 1

echo.
echo Done: "%DIST%"
dir /b "%DIST%"
goto :done


:done
popd
endlocal
exit /b 0

rem ---------------------------------------------------------------
rem  :fetch_mesa - download, verify and unpack the mesa tarball
rem ---------------------------------------------------------------
:fetch_mesa
echo Fetching %SRC%
if not exist "%SRC%\.git" git init "%SRC%"
git -C "%SRC%" remote add origin https://gitlab.freedesktop.org/mesa/mesa.git 2>nul
git -C "%SRC%" remote set-url origin https://gitlab.freedesktop.org/mesa/mesa.git
git -C "%SRC%" fetch --depth 1 origin 0a72b89a4fdcd5b4f70ecc698ba5651e66745d6a || exit /b 1
git -C "%SRC%" checkout --detach FETCH_HEAD || exit /b 1
git -C "%SRC%" rev-parse HEAD
exit /b 0

rem ---------------------------------------------------------------
rem  :apply <patch> - idempotent patch application
rem ---------------------------------------------------------------
:apply
set PATCH=%~1
git.exe apply --check --directory="%SRC%" "%PATCH%" 2>nul
if not errorlevel 1 (
  git.exe apply --directory="%SRC%" "%PATCH%" || exit /b 1
  echo   applied %PATCH%
  exit /b 0
)
git.exe apply --reverse --check --directory="%SRC%" "%PATCH%" 2>nul
if not errorlevel 1 (
  echo   already applied %PATCH%
  exit /b 0
)
echo ERROR: patch does not apply: %PATCH%
exit /b 1

rem ---------------------------------------------------------------
rem  :mold - replace ld.lld with mold and install the LTO DLLs
rem ---------------------------------------------------------------
:mold
set "MOLD_ZIP=%TEMP%\mold-4fcda6b35f62df9e86536d1d98ee2f2cf74c3662.zip"
set "LTO_7Z=%TEMP%\lto-libs-23.1.8.7z"
set "MOLD_DIR=%TEMP%\mold-extract"
set "LTO_DIR=%MINGW_ROOT%\mold-lto"

if exist "%MOLD_DIR%" rd /s /q "%MOLD_DIR%"
if exist "%LTO_DIR%" rd /s /q "%LTO_DIR%"
mkdir "%MOLD_DIR%" || exit /b 1
mkdir "%LTO_DIR%" || exit /b 1

curl.exe -fL --retry 3 -o "%MOLD_ZIP%" "https://github.com/Litttlefish/build-mesa/releases/download/mold-test/mold-cdce745db631a96bd052395ef77fe90c073ab9f7.zip" || exit /b 1
curl.exe -fL --retry 3 -o "%LTO_7Z%" "https://github.com/Litttlefish/build-mesa/releases/download/mold-test/lto-libs-23.1.8.7z" || exit /b 1

tar -xf "%MOLD_ZIP%" -C "%MOLD_DIR%" || exit /b 1
tar -xf "%LTO_7Z%" -C "%LTO_DIR%" || exit /b 1
if not exist "%MOLD_DIR%\mold.exe" exit /b 1

for %%f in (libLTO.dll libLLVM-23.dll libffi-8.dll libxml2-16.dll libiconv-2.dll libcharset-1.dll libz-1.dll zlib1.dll libzstd.dll libstdc++-6.dll libgcc_s_seh-1.dll libwinpthread-1.dll) do (
  if not exist "%LTO_DIR%\%%f" (
    echo ERROR: missing %%f in LTO archive
    exit /b 1
  )
)

copy /Y "%MOLD_DIR%\mold.exe" "%MINGW_ROOT%\bin\ld.lld.exe" || exit /b 1
set "MOLD_LTO_LIBRARY=%LTO_DIR%\libLTO.dll"

"%MINGW_ROOT%\bin\ld.lld.exe" --version || exit /b 1
exit /b 0

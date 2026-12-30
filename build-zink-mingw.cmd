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

set MESA_VERSION=26.3.2
set MESA_SHA256=a517285df253e605b5f5cb3ed600c2b2d44540e32ce46aa118d244bec89b103d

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
curl -L -o "%TEMP%\mold.zip" "https://github.com/rui314/mold/releases/download/v3.1.0/mold-3.1.0-x86_64-windows.zip"

mkdir "%TEMP%\mold-extract" 2>nul
tar -xf "%TEMP%\mold.zip" -C "%TEMP%\mold-extract"

dir /s /b "%TEMP%\mold-extract\mold.exe"

copy /Y "%TEMP%\mold-extract\bin\mold.exe" "%MINGW_ROOT%\bin\ld.mold.exe"

set PATH=%MINGW_ROOT%\bin;%PATH%

set FLAVOR=%ZINK_FLAVOR%
if "%FLAVOR%"=="" set FLAVOR=sse2
set SRC=mesa-%MESA_VERSION%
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
call :apply patches\gallium-static-build.patch    || exit /b 1
call :apply patches\zink-static-build.patch       || exit /b 1
call :apply patches\zink-swapchain-fix.patch      || exit /b 1
call :apply patches\windows-shader-cache-db.patch || exit /b 1
call :apply patches\01-glthread-wgl.patch || exit /b 1
call :apply patches\02-wgl-no-error.patch || exit /b 1
call :apply patches\03-wgl-kopper-loader-info.patch || exit /b 1
call :apply patches\04-util-barrier-serial.patch || exit /b 1
call :apply patches\05-util-futex-timeout.patch || exit /b 1
call :apply patches\06-zink-cache-key-build-id.patch || exit /b 1
call :apply patches\07-zink-vblank-present.patch || exit /b 1
call :apply patches\08-util-thread-names.patch || exit /b 1
call :apply patches\10-win-thread-priorities.patch || exit /b 1
call :apply patches\11-zink-disable-clientptr-windows.patch || exit /b 1
call :apply patches\13-zink-avoid-texel-buffer-sso.patch || exit /b 1
call :apply patches\experiment-zink-lazy-barrier.patch || exit /b 1
@REM call :apply patches\experiment-zink-swapchain-acquire-stage.patch || exit /b 1
call :apply patches\experiment-zink-update-barriers-batch.patch || exit /b 1
@REM call :apply patches\experiment-zink-function-barrier-batch.patch || exit /b 1
@REM --- optional upstream glthread test (apply after current stable stack) ---
call :apply patches\experiment-zink-upstream-glthread-test.patch || exit /b 1
call :apply patches\experiment-zink-vtn-specialization.patch || exit /b 1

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
    -Dc_ld = "-fuse-ld=mold" ^
    -Dcpp_ld = "-fuse-ld=mold" ^
    -Dc_args="-march=x86-64-v3 -std=c23 -flto=thin -ffat-lto-objects  -ffunction-sections -fdata-sections -fomit-frame-pointer" ^
    -Dcpp_args="-march=x86-64-v3 -std=c++23 -flto=thin -ffat-lto-objects  -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -fno-rtti" ^
    -Dc_link_args="-flto=thin -Wl,--fat-lto-objects -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--strip-all, -Wl,--gc-sections -Wl,--as-needed -static" ^
    -Dcpp_link_args="-flto=thin -Wl,--fat-lto-objects -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--strip-all, -Wl,--gc-sections -Wl,--as-needed -static" ^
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
    -Dc_ld = "-fuse-ld=mold" ^
    -Dcpp_ld = "-fuse-ld=mold" ^
    -Dc_args="-march=x86-64-v2 -std=c23 -flto=thin -ffat-lto-objects  -ffunction-sections -fdata-sections -fomit-frame-pointer" ^
    -Dcpp_args="-march=x86-64-v2 -std=c++23 -flto=thin -ffat-lto-objects  -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -fno-rtti" ^
    -Dc_link_args="-flto=thin -Wl,--fat-lto-objects -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--strip-all, -Wl,--gc-sections -Wl,--as-needed -static" ^
    -Dcpp_link_args="-flto=thin -Wl,--fat-lto-objects -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--strip-all, -Wl,--gc-sections -Wl,--as-needed -static" ^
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
set TARBALL=mesa-%MESA_VERSION%.tar.xz
if not exist "%TARBALL%" (
  echo Downloading %TARBALL%
  curl.exe -sfLo "%TARBALL%" "https://archive.mesa3d.org/%TARBALL%" || exit /b 1
)
echo Checking %TARBALL% sha256
set HASH=
for /f "tokens=*" %%s in ('certutil.exe -hashfile "%TARBALL%" sha256 ^| findstr /r "^[0-9a-f][0-9a-f]*$"') do set HASH=%%s
if /i not "%HASH%"=="%MESA_SHA256%" (
  echo ERROR: sha256 mismatch for %TARBALL%
  exit /b 1
)
echo Unpacking %TARBALL%
tar.exe -xf "%TARBALL%" || exit /b 1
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

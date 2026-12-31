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
curl -L -o "%TEMP%\mold.zip" "https://productionresultssa12.blob.core.windows.net/actions-results/0e83793b-6b7b-8314-9694-3a7c3ecfe889/workflow-job-run-0ff433ad-afc3-5e01-8aa9-375f39a98efd/artifacts/7a3ab8bae071a4aabe880c33c024e2f06f5896d82eda996e5ea36102ae3188d4.zip?rscd=attachment%3B+filename%3D%22win-x86_64.zip%22&rsct=application%2Fzip&se=2026-12-31T03%3A58%3A03Z&sig=XA%2BeCP%2Feyx0cPdbp9FnPAGBp9gbttPxABlKaBQtZQyE%3D&ske=2026-12-31T07%3A29%3A20Z&skoid=ca7593d4-ee42-46cd-af88-8b886a2f84eb&sks=b&skt=2026-12-31T03%3A29%3A20Z&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skv=2025-11-05&sp=r&spr=https&sr=b&st=2026-12-31T03%3A47%3A58Z&sv=2025-11-05
  out=win-x86_64.zip"

mkdir "%TEMP%\mold-extract" 2>nul
tar -xf "%TEMP%\mold.zip" -C "%TEMP%\mold-extract"
tar -xf "%TEMP%\mold-extract\mold-3.1.0-x86_64-windows.zip" -C "%TEMP%\mold-extract"

dir /s /b "%TEMP%\mold-extract\bin\mold.exe"

copy /Y "%TEMP%\mold-extract\bin\mold.exe" "%MINGW_ROOT%\bin\ld.mold.exe"

set PATH=%MINGW_ROOT%\bin;%PATH%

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
    -Dc_args="-march=x86-64-v3 -std=c23 -flto -ffunction-sections -fdata-sections -fomit-frame-pointer -ffp-contract=fast -fms-extensions" ^
    -Dcpp_args="-march=x86-64-v3 -std=c++23 -flto -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -fno-rtti -ffp-contract=fast -fms-extensions" ^
    -Dc_link_args="-flto -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -fuse-ld=mold" ^
    -Dcpp_link_args="-flto -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -fuse-ld=mold" ^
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
    -Dc_args="-march=x86-64-v2 -std=c23 -flto -ffunction-sections -fdata-sections -fomit-frame-pointer -ffp-contract=fast -fms-extensions" ^
    -Dcpp_args="-march=x86-64-v2 -std=c++23 -flto -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-exceptions -ffp-contract=fast -fno-rtti -fms-extensions" ^
    -Dc_link_args="-flto -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -fuse-ld=mold" ^
    -Dcpp_link_args="-flto -Wl,--icf=all -Wl,--no-insert-timestamp -Wl,--gc-sections -fuse-ld=mold" ^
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
git -C "%SRC%" fetch --depth 1 origin d751a95b063139bb2fa7cce282eeaaeccee38869 || exit /b 1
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

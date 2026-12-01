param (
    [string] $TargetBranch = $null
)

function Rasterize-ApplicationIcon {
    if (-not (Test-Path (Get-Alias inkscape).Definition)) {
        Write-Warning 'Could not rasterize application icon: inkscape not found!'
        return
    }

    if (-not (Test-Path (Get-Alias icomake).Definition)) {
        Write-Warning 'Could not rasterize application icon: icomake not found!'
        return
    }

    Write-Host 'Rasterizing application icon...' -ForegroundColor Yellow

    $outputSizes = 16, 24, 32, 48, 64, 96, 128, 256
    $outputNameArray = $outputSizes | ForEach-Object { ".\obj\Reclaimer_$($_).png" }

    foreach ($size in $outputSizes) {
        $inputFile = if ($size -le 48) { '.\obj\res\Reclaimer48.svg' } else { '.\obj\res\Reclaimer.svg' }
        
        #this is piped to Out-Null to make it wait for the inkscape process to finish before continuing, otherwise it might not be finished by the time icomake is called
        inkscape --export-filename=".\obj\Reclaimer_$size.png" --export-overwrite --export-width=$size --export-height=$size "$inputFile" | Out-Null
    }

    icomake ".\obj\Reclaimer.ico" $outputNameArray | Out-Null

    Copy-Item ".\obj\Reclaimer.ico" -Destination "$buildRoot\Reclaimer\Reclaimer\Resources\Reclaimer.ico" -Force
}

function Rasterize-InstallerResources {
    if (-not (Test-Path (Get-Alias inkscape).Definition)) {
        Write-Warning 'Could not rasterize installer resources: inkscape not found!'
        return
    }

    Write-Host 'Rasterizing installer resources...' -ForegroundColor Yellow

    foreach ($fileName in '.\obj\res\bannerbmp.svg', '.\obj\res\dlgbmp.svg') {
        [IO.File]::WriteAllText($fileName, ([IO.File]::ReadAllText($fileName) -replace '#VERSION#', $assemblyVersion))
    }

    inkscape --export-filename=".\obj\Banner.png" --export-width=493 --export-height=58 ".\obj\res\bannerbmp.svg" | Out-Null
    inkscape --export-filename=".\obj\Background.png" --export-width=493 --export-height=312 ".\obj\res\dlgbmp.svg" | Out-Null

    Copy-Item ".\obj\Banner.png", ".\obj\Background.png" -Destination "$buildRoot\Reclaimer\Reclaimer.Setup" -Force
}

function Build-Installer {

    # build Reclaimer on its own first, otherwise the DefineConstants override for the installer would also apply to all dependencies
    Write-Host 'Building Reclaimer...' -ForegroundColor Yellow
    dotnet build "$buildRoot\Reclaimer\Reclaimer\Reclaimer.csproj" -c Release -r win-x64 --property:Platform=x64 --property:AssemblyVersion=$assemblyVersion --no-logo

    Write-Host 'Building Installer...' -ForegroundColor Yellow
    dotnet build "$buildRoot\Reclaimer\Reclaimer.Setup\Reclaimer.Setup.wixproj" -c Release --property:Platform=x64 --property:AssemblyVersion=$assemblyVersion --property:DefineConstants="UseCustomImages" --no-dependencies

}

function Build-ImportScript {
    Set-Alias blender "C:\Program Files\Blender Foundation\Blender 4.2\blender.exe"

    if (-not (Test-Path (Get-Alias blender).Definition)) {
        Write-Warning 'Could not build RMF Importer: blender not found!'
        return
    }

    Write-Host 'Building RMF Importer...' -ForegroundColor Yellow

    # copy RMF importer files
    Copy-Item "$buildRoot\Reclaimer\Reclaimer.RMFImporter\Reclaimer" ".\obj\RMFImporter\Reclaimer" -Recurse
    Copy-Item "$buildRoot\Reclaimer\Reclaimer.RMFImporter\README.md" ".\obj\RMFImporter\Reclaimer\README.txt"

    # cleanup python cache files
    Get-ChildItem ".\obj\RMFImporter\Reclaimer" -Directory -Recurse `
        | Where-Object { $_.Name -eq '__pycache__' -or $_.Name -eq 'tests' } `
        | Remove-Item -Recurse -Force

    # remove the blender manifest so it doesnt get included in the cross platform zip
    Remove-Item ".\obj\RMFImporter\Reclaimer\blender_manifest.toml"

    # create RMF Importer plugin zip (cross platform)
    # do this before wheels downloaded so it doesnt include them in the zip
    Compress-Archive ".\obj\RMFImporter\Reclaimer" ".\bin\reclaimer_rmf_importer-$scriptVersion-xplatform.zip" -CompressionLevel Optimal

    # restore the blender manifest now that we are building the 4.2+ zips
    Copy-Item "$buildRoot\Reclaimer\Reclaimer.RMFImporter\Reclaimer\blender_manifest.toml" ".\obj\RMFImporter\Reclaimer\"

    # prepare wheels for Blender 4.2+
    # need to disable version check because it gets treated as an error
    # using older pyside6 version for linux because it allows a manylinux_2_28 target which gives slightly wider linux support (2018+)
    # (after 6.9.3 they moved to manylinux_2_34 which is 2021+)
    py -m pip download pyside6==6.11.1 --disable-pip-version-check --dest ".\obj\RMFImporter\Reclaimer\wheels" --only-binary=:all: --python-version 3.10 --implementation cp --abi abi3 --platform win_amd64
    py -m pip download pyside6==6.11.1 --disable-pip-version-check --dest ".\obj\RMFImporter\Reclaimer\wheels" --only-binary=:all: --python-version 3.10 --implementation cp --abi abi3 --platform win_arm64
    py -m pip download pyside6==6.9.3 --disable-pip-version-check --dest ".\obj\RMFImporter\Reclaimer\wheels" --only-binary=:all: --python-version 3.10 --implementation cp --abi abi3 --platform manylinux_2_28_x86_64
    py -m pip download pyside6==6.11.1 --disable-pip-version-check --dest ".\obj\RMFImporter\Reclaimer\wheels" --only-binary=:all: --python-version 3.10 --implementation cp --abi abi3 --platform macosx_13_0_universal2

    # remove addons package to save space as it is not used by the importer
    Get-ChildItem ".\obj\RMFImporter\Reclaimer\wheels" -Filter pyside6_addons*.whl `
        | Remove-Item

    # the windows pyside6_essentials package v6.11.1 has debug files with super long paths that overflow the 260 character path limit when long path is not enabled
    Get-ChildItem .\obj\RMFImporter\Reclaimer\wheels\ -Filter pyside6_essentials*-win*.whl `
        | .\Fix-Wheel.ps1

    # blender doesnt natively support the macosx _universal2 tag yet so we need to duplicate and rename the wheels to _x86_64 and _arm64 in order to build addons for mac
    Get-ChildItem ".\obj\RMFImporter\Reclaimer\wheels" -Filter *_universal2.whl `
        | ForEach-Object {
            Copy-Item $_.FullName ($_.FullName -replace '_universal2.whl', '_x86_64.whl')
            Copy-Item $_.FullName ($_.FullName -replace '_universal2.whl', '_arm64.whl')
        }

    Get-ChildItem ".\obj\RMFImporter\Reclaimer\wheels" -Filter *_universal2.whl `
        | Remove-Item

    # build extension zips for Blender 4.2+
    blender --command extension build --split-platforms --source-dir ".\obj\RMFImporter\Reclaimer" --output-dir ".\bin\"
}

function Copy-Artifacts {
    Write-Host 'Collecting Artifacts...' -ForegroundColor Yellow

    # copy installer MSI
    Get-ChildItem "$buildRoot\Reclaimer\Reclaimer.Setup\bin\*\Release" -Filter 'Reclaimer.Setup.msi' -Recurse `
        | ForEach-Object {
            $lang = [IO.Directory]::GetParent($_).Name
            $platform = [IO.Directory]::GetParent($_).Parent.Parent.Name
            Copy-Item -Path $_ -Destination ".\bin\Reclaimer.Setup-v$assemblyVersion_$platform.msi"
        }
}


$ErrorActionPreference = 'Stop'

Clear-Host
Push-Location $PSScriptRoot


# this requires inkscape to be installed and requires icomake.exe to be in the resources folder
# icomake can be found at https://github.com/tringi/icomake

Set-Alias inkscape 'C:\Program Files\Inkscape\bin\inkscape.exe'
Set-Alias icomake '.\Resources\icomake.exe'


Write-Host 'Preparing directory...' -ForegroundColor Yellow
Remove-Item '.\obj', '.\bin' -Recurse -Force -ErrorAction Ignore
New-Item bin -ItemType Directory | Out-Null
New-Item obj -ItemType Directory | Out-Null
Copy-Item .\Resources .\obj\res -Recurse | Out-Null


$buildRoot = '..\..'

if ($TargetBranch) {
    $buildRoot = '.\obj'

    Write-Host 'Preparing source files...' -ForegroundColor Yellow
    git clone --quiet --branch $TargetBranch -- https://github.com/Gravemind2401/Reclaimer.git ".\obj\Reclaimer"
    git clone --quiet -- https://github.com/Gravemind2401/Studio.git ".\obj\Studio"
}

# generate version number
Push-Location "$buildRoot\Reclaimer"
$buildNumber = [int](git rev-list --count `@)
$assemblyVersion = "2.1.$buildNumber"
Pop-Location

$scriptVersion = (Select-String -Path $buildRoot\Reclaimer\Reclaimer.RMFImporter\Reclaimer\__init__.py -Pattern "'version': \((.+)\)").Matches[0].Groups[1].Value.Replace(' ', '').Replace(',', '.')

Write-Host "Reclaimer $assemblyVersion" -ForegroundColor Yellow -BackgroundColor Black
Write-Host "RMF Importer $scriptVersion" -ForegroundColor Yellow -BackgroundColor Black

Rasterize-ApplicationIcon
Rasterize-InstallerResources
Build-Installer
Build-ImportScript
Copy-Artifacts


Start-Process ".\bin\"


Pop-Location
$ErrorActionPreference = "Stop"

function Confirm-Sha256($path, $expected) {
    # Get-FileHash is not available when Windows PowerShell is started from a cmd in PowerShell 7
    $stream = (Get-Item -Path $path).OpenRead()
    try {
        $hash = [System.Security.Cryptography.SHA256]::Create().ComputeHash($stream)
    }
    finally {
        $stream.Dispose()
    }
    $actual = [System.BitConverter]::ToString($hash) -replace "-", ""
    if ($actual -ne $expected) {
        throw "SHA-256 mismatch: ${path} (expected: ${expected}, actual: ${actual})"
    }
}

$tempDir = "${env:USERPROFILE}\.olive\tmp-$([guid]::NewGuid())"
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

try {
    ## install ort

    $olivePackagesPath = "${env:USERPROFILE}\.olive\packages"
    $ortPath = "${olivePackagesPath}\ort"
    $ortVersion = "82.1.0"
    $ortSha256 = "3fbd378a22fc390d59d737b76e29dffa6ec61dcaed425c26bc8c403d9837de12"
    $ortReleaseUrl = "https://github.com/oss-review-toolkit/ort/releases/download/${ortVersion}/ort-${ortVersion}.zip"

    # Check if the package is already installed in global path.
    Write-Output "You need ort(https://github.com/oss-review-toolkit/ort) to use olive-cli."
    $globalOrtPath = "${env:PROGRAMFILES}\ort";
    if (Test-Path $globalOrtPath) {
        Write-Output "ort is already installed in global path."
        Write-Output "Although the ort is already installed in global path, olive-cli uses the ort in the ${ortPath}."
    }

    # Check if the ort is already installed in $HOME\.olive\packages\ort.
    if (Test-Path -Path $ortPath) {
        Write-Output "ort is already installed in ${ortPath}."
        $userInput = Read-Host -Prompt "Do you want to replace the ort with v${ortVersion}? (y/n) "
        if (!($userInput -eq 'y' -or $userInput -eq 'Y')) {
            Write-Output "Installation canceled..."
            exit
        }
    }
    # If the package is not installed, ask if the user wants to install it.
    else {
        $userInput = Read-Host -Prompt "Do you want to download the ort v${ortVersion} to the ${ortPath}? (y/n) "
        if (!($userInput -eq 'y' -or $userInput -eq 'Y')) {
            Write-Output "Installation canceled..."
            exit
        }
    }

    # If $env:USERPROFILE\.olive.packages directory doesn't exist, create it
    if (!(Test-Path -Path $olivePackagesPath)) {
        # if not, create the directory
        Write-Output "Folder doesn't exist: ${olivePackagesPath}"
        Write-Output "Creating folder: ${olivePackagesPath}"
        New-Item -ItemType Directory -Force -Path $olivePackagesPath
        Write-Output ""
    }

    # Downalod olive-cli zip file
    Write-Output "Downloading ort v${ortVersion} from: ${ortReleaseUrl}"
    Invoke-WebRequest -Uri $ortReleaseUrl -OutFile "${tempDir}\ort.zip"
    Confirm-Sha256 "${tempDir}\ort.zip" $ortSha256

    # Extract the downloaded file
    Write-Output "Extract file: ${tempDir}\ort.zip"
    Expand-Archive -Path "${tempDir}\ort.zip" -DestinationPath $tempDir -Force
    if (Test-Path -Path $ortPath) {
        Remove-Item -Path $ortPath -Recurse -Force
    }
    Move-Item -Path "${tempDir}\ort-${ortVersion}" -Destination $ortPath

    Write-Output "ort v${ortVersion} is installed in ${ortPath}."

    ## olive cli install

    # if olive-cli already exists, ask if the user wants to replace it
    $oliveCliPath = "$env:PROGRAMFILES\olive-cli";
    if (Test-Path $oliveCliPath) {
        $userInput = Read-Host -Prompt "The olive-cli.exe exists. Would you like to replace? (y/n)"
        if (!($userInput -eq 'y' -or $userInput -eq 'Y')) {
            Write-Output "Installation canceled..."
            exit
        }
    }

    # Get latest release and get Asset URL
    $latest_release_url = "https://api.github.com/repos/kakao/olive-cli/releases/latest";
    $release = Invoke-RestMethod -Uri $latest_release_url;
    $asset = $release.assets | Where-Object { $_.name -like "*Windows*" }
    $assetUrl = $asset.browser_download_url
    $assetSha256 = $asset.digest -replace "^sha256:", ""

    # Downalod olive-cli zip file
    Write-Output "Downloading from: ${assetUrl}"
    Invoke-WebRequest -Uri $assetUrl -OutFile "${tempDir}\olive-cli.zip"
    Confirm-Sha256 "${tempDir}\olive-cli.zip" $assetSha256

    # Extract the downloaded file
    Write-Output "Extract file: ${tempDir}\olive-cli.zip"
    Expand-Archive -Path "${tempDir}\olive-cli.zip" -DestinationPath $tempDir -Force

    $extractedAnalyzerJarPath = "${tempDir}\olive-analyzer.jar"
    if (!(Test-Path -Path $extractedAnalyzerJarPath)) {
        throw "Cannot find olive-analyzer.jar in the downloaded archive."
    }

    $oliveAnalyzerPath = "${olivePackagesPath}\olive-analyzer"
    $oliveAnalyzerJarPath = "${oliveAnalyzerPath}\olive-analyzer.jar"
    if (Test-Path -Path $oliveAnalyzerJarPath) {
        $userInput = Read-Host -Prompt "The olive-analyzer.jar exists. Would you like to replace? (y/n)"
        if (!($userInput -eq 'y' -or $userInput -eq 'Y')) {
            Write-Output "Installation canceled..."
            exit
        }
    }

    # Make olive-cli directory if not exists.
    $destinationPath = "${env:PROGRAMFILES}\olive-cli"
    if (!(Test-Path -Path $destinationPath )) {
        # if not, create the directory
        Write-Output "Create olive-cli folder in C:\Program Files"
        New-Item -ItemType Directory -Force -Path $destinationPath
        Write-Output ""
    }

    # Copy olive-cli to Program Files so that it has the permissions of Program Files
    Write-Output "Copy olive-cli.exe to C:\Program Files\olive-cli."
    Copy-Item -Path "${tempDir}\olive-cli.exe" -Destination $destinationPath -Force
    Copy-Item -Path "${tempDir}\NOTICE.md" -Destination $destinationPath -Force

    if (!(Test-Path -Path $oliveAnalyzerPath)) {
        Write-Output "Create olive-analyzer folder in ${olivePackagesPath}"
        New-Item -ItemType Directory -Force -Path $oliveAnalyzerPath
        Write-Output ""
    }
    Write-Output "Move olive-analyzer.jar to ${oliveAnalyzerJarPath}"
    Move-Item -Path $extractedAnalyzerJarPath -Destination $oliveAnalyzerJarPath -Force
    Write-Output "olive-analyzer.jar is installed in ${oliveAnalyzerJarPath}."

    # Get the current PATH variable
    $path = [Environment]::GetEnvironmentVariable("Path", "Machine")

    # Add olive.exe if path does not contain olive.exe
    if ($path -notlike "*$destinationPath*") {
        # append the program path to the current PATH
        $newPath = $path + ";" + "$destinationPath";

        # set the new PATH permanently
        [Environment]::SetEnvironmentVariable("Path", $newPath, "Machine")

        # set the new PATH for the current session
        $env:Path = $newPath
    }

    try {
        $path = (Get-Command olive-cli).Source
        Write-Output "Installation completed successfully."
    }
    catch {
        Write-Output "Installation failed."
    }
}
finally {
    Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
}

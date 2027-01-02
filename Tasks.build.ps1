param(
	[System.IO.DirectoryInfo] $Folder = (Join-Path "Nuget" "EnvironmentModuleCore"),
	[string] $NugetSource = "https://api.nuget.org/v3/index.json",
	[string] $PowershellExecutable = "pwsh",
	[string] $Suffix = "local",
	[string] $NuGetApiKey = $null,
	[switch] $AllowPrerelease
)

function Restore-NugetLibraries() {
	# Create the nuget directory
	$nugetDirectory = Join-Path $PSScriptRoot "Nuget"
	$packagesDirectory = Join-Path $nugetDirectory "packages"

	New-Item -ItemType directory -Force $nugetDirectory
	Push-Location $nugetDirectory
	
	$csprojPath = Join-Path $nugetDirectory "Restore.tmp.csproj"
	$prereleaseFlag = if ($AllowPrerelease) { "-*" } else { "" }
	
	# Create a temporary project file
@"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="EnvironmentModuleCore" Version="*$prereleaseFlag" />
  </ItemGroup>
</Project>
"@ | Set-Content -Path $csprojPath -Encoding UTF8

	# Download the nuget packages
	dotnet restore "$csprojPath" --source $NugetSource --packages "$packagesDirectory"
	
	# Copy the downloaded dll to the root directory
	$dll = Get-ChildItem -Path "$packagesDirectory" -Filter "EnvironmentModuleCore.dll" -Recurse |
		   Where-Object { $_.FullName -match "lib[/\\](net8\.0|netstandard2\.\d)" } |
		   Select-Object -First 1

	if ($dll) {
		Copy-Item -Path $dll.FullName -Destination $PSScriptRoot -Force
		Write-Verbose "Found library $($dll.FullName)"
	} else {
		throw "EnvironmentModuleCore.dll was not found in NuGet package"
	}
	Pop-Location
	
	Remove-Item -Recurse -Force "$nugetDirectory"
}

task Prepare {
	<#
	.SYNOPSIS
	Download the latest compiled .Net Standard libraries from Nuget that are required to use the module.
	#>

	Restore-NugetLibraries
}

task Test {
	<#
	.SYNOPSIS
	Run the script analyser over the module code. The pester tests for the module are 
	#>

	if ((Get-ChildItem "Test").count -eq 0) {
		Write-Warning "The test folder submodule was not checked out correctly"
		return
	}

	New-Item -ItemType Directory "TestResults" -Force | Out-Null

	& "$PowershellExecutable" -NoProfile -Command { 
		Import-Module Pester
		Import-Module (Join-Path "." "EnvironmentModuleCore.psd1")

		$files = ((Get-ChildItem "*.ps1") | Where-Object { ($_.Name -ne "Tasks.build.ps1") -and ($_.Name -ne "SetupEnvironment.ps1") } | Select-Object -ExpandProperty "FullName" )
		Set-Location "Test"
		$pesterConfig = [PesterConfiguration]::Default
		$pesterConfig.Run.Path = "."
		$pesterConfig.TestResult.OutputPath = "../TestResults/TestResults.xml"
		$pesterConfig.TestResult.Enabled = $true

		$pesterConfig.CodeCoverage.Enabled = $true
		$pesterConfig.CodeCoverage.Path = $files
		$pesterConfig.Output.Verbosity = "Detailed"
		$pesterConfig.CodeCoverage.OutputPath = "../TestResults/Coverage.xml"
		Invoke-Pester -Configuration $pesterConfig
	}
}

task Pack {
    <#
    .SYNOPSIS
	Copy the relevant files to the specified output folder.
	#>
	if($null -eq $Folder) {
		Write-Error "Please specify the output folder parameter"
		return
	}

	Push-Location
	Set-Location "$PSScriptRoot"

	# Create the package directory
	if($null -eq $Folder) {
		$Folder = (Join-Path "package" "EnvironmentModuleCore")
	}

	if(Test-Path $Folder) {
		Remove-Item -Recurse -Force $Folder
	}

	New-Item -ItemType directory $Folder

	# Copy the relevant items to the package folder
	Copy-Item "*.ps*1" $Folder -Exclude "Tasks.build.ps1", "SetupEnvironment.ps1", "Tasks.build.ps1"
	Copy-Item "*.dll" $Folder
	Copy-Item "LICENSE.md" $Folder
	Copy-Item "*.ps1xml" $Folder
	Copy-Item "Templates" $Folder -Recurse
	Copy-Item "Extensions" $Folder -Recurse

	if(-not [string]::IsNullOrEmpty($Suffix)) {
		Update-ModuleManifest "$(Join-Path $Folder 'EnvironmentModuleCore.psd1')" -Prerelease "$Suffix"
	}
}

task Deploy {
    <#
    .SYNOPSIS
	Copy the relevant files to the specified output folder and publish it via nuget afterwards.
	#>
	Publish-Module -Path "$Folder" -Verbose -Repository $NugetSource -NuGetApiKey $NuGetApiKey
}
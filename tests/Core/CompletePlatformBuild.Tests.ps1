BeforeAll {
    $root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Import-Module "$root/system/OpenGuidePlatform.PowerShell.GuideSiteBuild/OpenGuidePlatform.PowerShell.GuideSiteBuild.psm1" -Force
    Import-Module "$root/system/OpenGuidePlatform.PowerShell.PlatformBuild/OpenGuidePlatform.PowerShell.PlatformBuild.psm1" -Force
}
Describe 'Complete platform execution decisions' {
    BeforeEach {
        $global:OgpPlatformOperations=[Collections.Generic.List[string]]::new()
        Mock Get-PlatformBuildVersion -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild { [pscustomobject]@{SemVer='1.0.0-preview';Sha=('a'*40)} }
        Mock Get-GuideHugoToolchain -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild {}
        Mock Import-Module -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild {}
        Mock Invoke-PlatformBuildOperation -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild { $global:OgpPlatformOperations.Add($Operation) }
        Mock Test-PlatformCandidateSample -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild { $global:OgpPlatformOperations.Add('Sample'); if($global:OgpSampleFails){throw 'Sample rejected'} }
        $global:OgpSampleFails=$false
    }
    It 'runs package acceptance and sample before any explicit publication' {
        Invoke-PlatformBuild -WorkspaceRoot $TestDrive -OutputPath .processing/run
        $global:OgpPlatformOperations[-2]|Should -Be 'Test-OpenGuidePlatformPackage'
        $global:OgpPlatformOperations[-1]|Should -Be 'Sample'
        $global:OgpPlatformOperations|Should -Not -Contain 'Publish-PlatformRelease'
    }
    It 'requires explicit sample deployment for complete-run publication' {
        {Invoke-PlatformBuild -WorkspaceRoot $TestDrive -Publish}|Should -Throw '*sample deployment and live verification*'
        Should -Invoke Invoke-PlatformBuildOperation -ModuleName OpenGuidePlatform.PowerShell.PlatformBuild -Times 0 -Exactly
    }
    It 'does not publish when sample acceptance fails' {
        $global:OgpSampleFails=$true
        {Invoke-PlatformBuild -WorkspaceRoot $TestDrive -OutputPath .processing/run -Publish -DeploySample -DeploymentEnvironment preview}|Should -Throw '*Sample rejected*'
        $global:OgpPlatformOperations|Should -Not -Contain 'Publish-PlatformRelease'
    }
    It 'packages a versioned candidate without consuming it before approval' {
        Invoke-PlatformBuild -Stage Package -WorkspaceRoot $TestDrive -OutputPath .processing/candidate -Version '1.0.0-preview'
        $global:OgpPlatformOperations.Count|Should -Be 1
        $global:OgpPlatformOperations[0]|Should -Be 'Package-OpenGuidePlatform'
    }
}
Describe 'CI candidate approval ordering' {
    BeforeAll {
        Import-Module powershell-yaml -MinimumVersion 0.4.12
        $pipeline=Get-Content "$root/.github/workflows/main.yaml" -Raw|ConvertFrom-Yaml
    }
    It 'validates synthetic source and uploads a versioned package before approval-gated consumption' {
        $steps=@($pipeline.jobs.build.steps)
        $synthetic=@($steps|Where-Object {$_['run'] -eq './build.ps1 -Version 0.0.0-local -OutputPath .processing/platform-validation'})
        $versioned=@($steps|Where-Object {$_['run'] -eq './build.ps1 -Stage Package -Version $env:PLATFORM_VERSION -OutputPath .processing/platform-package'})
        $assets=@($steps|Where-Object {$_['id'] -eq 'assets'})
        $synthetic.Count|Should -Be 1
        $versioned.Count|Should -Be 1
        $assets.Count|Should -Be 1
        [array]::IndexOf($steps,$synthetic[0])|Should -BeLessThan ([array]::IndexOf($steps,$versioned[0]))
        [array]::IndexOf($steps,$versioned[0])|Should -BeLessThan ([array]::IndexOf($steps,$assets[0]))
        @($steps|Where-Object {$_['run'] -match 'build.ps1.*PLATFORM_VERSION' -and $_['run'] -notmatch '-Stage Package'}).Count|Should -Be 0
        $pipeline.jobs.sample.needs|Should -Be 'build'
        $pipeline.jobs.sample.secrets['preview-platform-approval']|Should -Be '${{ secrets.OGP_PREVIEW_APPROVAL }}'
    }
    It 'packages and consumes only the selected CI identity and publishes only stable tags' {
        $pipeline.jobs.build.outputs.version|Should -Be '${{ steps.gitversion.outputs.package-version }}'
        $pipeline.jobs.build.outputs['sample-target']|Should -Be '${{ steps.gitversion.outputs.sample-target }}'
        $pipeline.jobs.sample.with.target|Should -Be '${{ needs.build.outputs.sample-target }}'
        ($pipeline.jobs.build.steps|Where-Object {$_['name'] -eq 'Package versioned distribution without consuming it'}).env.PLATFORM_VERSION|Should -Be '${{ steps.gitversion.outputs.package-version }}'
        $pipeline.jobs.release['if']|Should -Match 'startsWith\(github.ref, ''refs/tags/v''\)'
        $pipeline.jobs.release['if']|Should -Match 'version != ''0.0.0-local'''
        $pipeline.jobs.release['if']|Should -Match '!contains\(needs.build.outputs.version, ''-''\)'
    }
}
AfterAll {Remove-Variable OgpPlatformOperations,OgpSampleFails -Scope Global -ErrorAction SilentlyContinue}

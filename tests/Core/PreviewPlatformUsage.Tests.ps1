BeforeAll {
    $root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Import-Module "$root/system/OpenGuidePlatform.PowerShell.GuideSiteBuild/OpenGuidePlatform.PowerShell.GuideSiteBuild.psm1" -Force
    $buildModule=Get-Module OpenGuidePlatform.PowerShell.GuideSiteBuild
    $originalModuleRoot=& $buildModule { $script:GuideBuildModuleRoot }
    $originalApproval=$env:OGP_PREVIEW_APPROVAL
    $originalActions=$env:GITHUB_ACTIONS
}
Describe 'Preview approval at real build and deployment entry points' {
    BeforeEach {
        $env:OGP_PREVIEW_APPROVAL=$null
        $env:GITHUB_ACTIONS=$null
        $workspace=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $platform=Join-Path $workspace 'candidate'
        $adoption=Join-Path $platform 'system/OpenGuidePlatform.PowerShell.GuideSiteAdoption'
        New-Item -ItemType Directory $adoption,"$workspace/.OpenGuidePlatform" -Force|Out-Null
        Copy-Item "$root/system/OpenGuidePlatform.PowerShell.GuideSiteAdoption/Resolve-OpenGuidePlatform.ps1","$root/system/OpenGuidePlatform.PowerShell.GuideSiteAdoption/Confirm-PlatformPackage.ps1" $adoption
        $manifest=@{schemaVersion=2;product='OpenGuidePlatform';version='2.3.0-Preview.1';channel='preview';sourceCommit=('a'*40);packages=@{GuideSite=@{sha256=('b'*64)}}}
        $manifest|ConvertTo-Json -Depth 8|Set-Content "$platform/release-manifest.json"
        @{product='OpenGuidePlatform';version=$manifest.version;sourceCommit=$manifest.sourceCommit}|ConvertTo-Json|Set-Content "$platform/platform.json"
        $approval=@{schemaVersion=1;scope='temporary-testing';approvedBy='Test operator';reason='Explicitly approved regression fixture';expiresAt=[DateTimeOffset]::UtcNow.AddHours(1).ToString('o');releases=@(@{releaseTag='v2.3.0-Preview.1';sourceCommit=('a'*40);guideSiteSha256=('b'*64)})}
        $approvalPath="$workspace/.OpenGuidePlatform/preview-approval.json"
        $approval|ConvertTo-Json -Depth 8|Set-Content $approvalPath
        & $buildModule { param($Directory) $script:GuideBuildModuleRoot=$Directory } "$platform/system/OpenGuidePlatform.PowerShell.GuideSiteBuild"
    }
    AfterEach {
        & $buildModule { param($Directory) $script:GuideBuildModuleRoot=$Directory } $originalModuleRoot
        $env:OGP_PREVIEW_APPROVAL=$originalApproval
        $env:GITHUB_ACTIONS=$originalActions
    }
    It 'rejects unapproved <selection> before executing package-owned validation' -ForEach @(
        @{selection='directory'},@{selection='ZIP'},@{selection='consent entrypoint'}
    ) {
        Remove-Item $approvalPath
        $marker=Join-Path $workspace 'package-code-executed'
        'param($PackageRoot,$Manifest) Set-Content (Join-Path (Split-Path $PackageRoot -Parent) package-code-executed) executed; throw "Package code executed"'|Set-Content "$adoption/Confirm-PlatformPackage.ps1"
        if($selection -eq 'ZIP'){
            $archive=Join-Path $workspace 'OpenGuidePlatform-GuideSite.zip'
            [IO.Compression.ZipFile]::CreateFromDirectory($platform,$archive)
            $manifest.packages.GuideSite.archive=Split-Path $archive -Leaf
            $manifest.packages.GuideSite.version=$manifest.version
            $manifest.packages.GuideSite.sha256=(Get-FileHash $archive).Hash.ToLowerInvariant()
            $manifest|ConvertTo-Json -Depth 8|Set-Content "$workspace/release-manifest.json"
            { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $archive }|Should -Throw '*explicit operator approval*'
        }elseif($selection -eq 'consent entrypoint'){
            { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Throw '*explicit operator approval*'
        }else{
            { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform }|Should -Throw '*explicit operator approval*'
        }
        Test-Path $marker|Should -BeFalse
    }
    It 'accepts exact unexpired consent and rejects an expired record at resolution' {
        { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Not -Throw
        $approval.expiresAt='2000-01-01T00:00:00Z'
        $approval|ConvertTo-Json -Depth 8|Set-Content $approvalPath
        { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Throw '*explicit operator approval*'
    }
    It 'checks externally supplied CI consent without creating a local approval' {
        $env:GITHUB_ACTIONS='true'
        Remove-Item $approvalPath
        $env:OGP_PREVIEW_APPROVAL=$approval|ConvertTo-Json -Depth 8
        { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Not -Throw
        Test-Path $approvalPath|Should -BeFalse
        $approval.releases[0].guideSiteSha256='c'*64
        $env:OGP_PREVIEW_APPROVAL=$approval|ConvertTo-Json -Depth 8
        { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Throw '*explicit operator approval*'
    }
    It 'refuses hosted preview use with only a site-local approval file' {
        $env:GITHUB_ACTIONS='true'
        { & "$adoption/Resolve-OpenGuidePlatform.ps1" -WorkspaceRoot $workspace -PlatformPath $platform -CheckPreviewConsent }|Should -Throw '*Hosted preview testing requires externally supplied*'
    }
    It 'rechecks expiry before resumed Build can read or use prepared output' {
        $approval.expiresAt='2000-01-01T00:00:00Z'
        $approval|ConvertTo-Json -Depth 8|Set-Content $approvalPath
        { Invoke-GuideSiteBuild -WorkspaceRoot $workspace -Stage Build -Target preview -OutputPath '.processing/result' }|Should -Throw '*explicit operator approval*'
    }
    It 'rechecks expiry before the direct deployment entry can call hosting' {
        $approval.expiresAt='2000-01-01T00:00:00Z'
        $approval|ConvertTo-Json -Depth 8|Set-Content $approvalPath
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot "$workspace/missing" -SourceCommit ('a'*40) -Target preview -DeploymentEnvironment preview -DeploymentAdapter missing.ps1 }|Should -Throw '*explicit operator approval*'
    }
    It 'rejects production even with exact preview consent at both real entry points' {
        { Invoke-GuideSiteBuild -WorkspaceRoot $workspace -Stage Build -Target production -OutputPath '.processing/result' }|Should -Throw '*Production requires published stable OGP*'
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot "$workspace/missing" -SourceCommit ('a'*40) -Target production -DeploymentAdapter missing.ps1 }|Should -Throw '*Production deployment requires published stable OGP*'
    }
    It 'rejects synthetic package production deployment before hosting' {
        $metadata=Get-Content "$platform/platform.json" -Raw|ConvertFrom-Json
        $metadata.version='0.0.0-local';$metadata|ConvertTo-Json|Set-Content "$platform/platform.json"
        $manifest.version='0.0.0-local';$manifest|ConvertTo-Json -Depth 8|Set-Content "$platform/release-manifest.json"
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot "$workspace/missing" -SourceCommit ('a'*40) -Target production -DeploymentAdapter missing.ps1 }|Should -Throw '*Production deployment requires published stable OGP*'
    }
    It 'rejects missing manifests at both real entry points, including a claimed stable identity' {
        Remove-Item "$platform/release-manifest.json"
        { Invoke-GuideSiteBuild -WorkspaceRoot $workspace -Stage Build -Target preview -OutputPath '.processing/result' }|Should -Throw '*coordinated release manifest*'
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot "$workspace/missing" -SourceCommit ('a'*40) -Target preview -DeploymentEnvironment preview -DeploymentAdapter missing.ps1 }|Should -Throw '*coordinated release manifest*'
        $metadata=Get-Content "$platform/platform.json" -Raw|ConvertFrom-Json
        $metadata.version='2.3.0';$metadata|ConvertTo-Json|Set-Content "$platform/platform.json"
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot "$workspace/missing" -SourceCommit ('a'*40) -Target production -DeploymentAdapter missing.ps1 }|Should -Throw '*coordinated release manifest*'
    }
    It 'cannot use a stable runtime to deploy preview-built output after consent is removed' {
        Remove-Item $approvalPath
        $metadata=Get-Content "$platform/platform.json" -Raw|ConvertFrom-Json
        $metadata.version='2.3.0';$metadata|ConvertTo-Json|Set-Content "$platform/platform.json"
        $manifest.version='2.3.0';$manifest.channel='stable';$manifest|ConvertTo-Json -Depth 8|Set-Content "$platform/release-manifest.json"
        $deployment=Join-Path $workspace 'deployment'
        New-Item -ItemType Directory "$deployment/site/.well-known" -Force|Out-Null
        'Preview fixture'|Set-Content "$deployment/site/index.html"
        @{sourceCommit=('a'*40);target='preview';platformVersion='2.3.0-Preview.1'}|ConvertTo-Json|Set-Content "$deployment/site/.well-known/open-guide-platform.json"
        New-GuideArtifactIdentity -ArtifactRoot "$deployment/site" -SourceCommit ('a'*40) -Target preview -Version '2.3.0-Preview.1'|ConvertTo-Json -Depth 10|Set-Content "$deployment/artifact-identity.json"
        @{Outcome='pass';SourceCommit=('a'*40);Target='preview'}|ConvertTo-Json|Set-Content "$deployment/artifact-validation.json"
        { Invoke-GuideArtifactDeployment -WorkspaceRoot $workspace -DeploymentRoot $deployment -SourceCommit ('a'*40) -Target preview -DeploymentEnvironment preview -DeploymentAdapter missing.ps1 }|Should -Throw '*Artifact platform version differs*'
    }
}

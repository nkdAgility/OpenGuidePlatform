BeforeAll {
    $root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $entry=Join-Path $root '.build/Get-PlatformVersion.ps1'
}

Describe 'Platform version selection for a pushed release tag' {
    BeforeEach {
        $fixture=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $fixture|Out-Null
        git init -q -b main $fixture
        git -C $fixture -c user.name=Test -c user.email=test@example.test commit --allow-empty -qm 'Release source'
        git -C $fixture tag v1.0.1
        git -C $fixture tag v1.0.1-Preview.6
        git -C $fixture tag v1.0.2
        $commit=(git -C $fixture rev-parse HEAD).Trim()
        $priorActions=$env:GITHUB_ACTIONS
        $priorRef=$env:GITHUB_REF
        $priorOutput=$env:GITHUB_OUTPUT
        $priorEvent=$env:GITHUB_EVENT_NAME
        $env:GITHUB_ACTIONS='true'
        $env:GITHUB_REF='refs/tags/v1.0.2'
        $env:GITHUB_OUTPUT=Join-Path $fixture 'github-output.txt'
        $env:GITHUB_EVENT_NAME='push'
    }
    AfterEach {
        $env:GITHUB_ACTIONS=$priorActions
        $env:GITHUB_REF=$priorRef
        $env:GITHUB_OUTPUT=$priorOutput
        $env:GITHUB_EVENT_NAME=$priorEvent
    }
    It 'uses the pushed exact tag even when other release tags identify the same commit' {
        $result=& $entry -WorkspaceRoot $fixture
        $result.SemVer|Should -BeExactly '1.0.2'
        $result.Sha|Should -BeExactly $commit
        Get-Content $env:GITHUB_OUTPUT|Should -Be @('semVer=1.0.2',"sha=$commit",'package-version=1.0.2','sample-target=auto')
    }
    It 'rejects a tag that does not identify the checked-out source' {
        git -C $fixture -c user.name=Test -c user.email=test@example.test commit --allow-empty -qm 'Later source'
        { & $entry -WorkspaceRoot $fixture }|Should -Throw '*does not identify the checked-out commit*'
    }
    It 'rejects an unsupported tag before calculating a version' {
        $env:GITHUB_REF='refs/tags/v1.0'
        { & $entry -WorkspaceRoot $fixture }|Should -Throw '*Unsupported platform release tag*'
    }
    It 'rejects noncanonical semantic version <Tag> without writing workflow outputs' -ForEach @(
        @{Tag='v01.0.0'}
        @{Tag='v1.0.0-.alpha'}
        @{Tag='v1.0.0-01'}
    ) {
        git -C $fixture tag $Tag
        $env:GITHUB_REF="refs/tags/$Tag"
        { & $entry -WorkspaceRoot $fixture }|Should -Throw '*Unsupported platform release tag*'
        Test-Path $env:GITHUB_OUTPUT|Should -BeFalse
    }
    It 'uses the exact prerelease tag when stable tags identify the same commit' {
        $env:GITHUB_REF='refs/tags/v1.0.1-Preview.6'
        $result=& $entry -WorkspaceRoot $fixture
        $result.SemVer|Should -BeExactly '1.0.1-Preview.6'
        $result.Sha|Should -BeExactly $commit
        Get-Content $env:GITHUB_OUTPUT|Should -Contain 'package-version=0.0.0-local'
    }
    It 'uses a synthetic nonproduction candidate for <Event> even on a stable-tagged commit' -ForEach @(
        @{Event='push';Target='preview'},@{Event='workflow_dispatch';Target='preview'},@{Event='pull_request';Target='canary'}
    ) {
        Import-Module "$root/system/OpenGuidePlatform.PowerShell.PlatformBuild/OpenGuidePlatform.PowerShell.PlatformBuild.psm1"
        $identity=Get-PlatformCIBuildIdentity -Version '1.0.2' -Ref 'refs/heads/main' -Event $Event -IsGitHubActions $true
        $identity.Version|Should -Be '0.0.0-local'
        $identity.SampleTarget|Should -Be $Target
    }
    It 'does not deploy a real stable package on a manual dispatch against its tag' {
        Import-Module "$root/system/OpenGuidePlatform.PowerShell.PlatformBuild/OpenGuidePlatform.PowerShell.PlatformBuild.psm1"
        $identity=Get-PlatformCIBuildIdentity -Version '1.0.2' -Ref 'refs/tags/v1.0.2' -Event workflow_dispatch -IsGitHubActions $true
        $identity.Version|Should -Be '0.0.0-local'
        $identity.SampleTarget|Should -Be preview
    }
}

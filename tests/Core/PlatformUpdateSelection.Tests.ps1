BeforeAll {
    $root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $resolver=Join-Path $root 'system/OpenGuidePlatform.PowerShell.GuideSiteAdoption/Resolve-OpenGuidePlatform.ps1'
    Import-Module powershell-yaml -MinimumVersion 0.4.12
}
Describe 'Platform update selection before loading replacement code' {
    BeforeEach {
        $workspace=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory "$workspace/.OpenGuidePlatform" -Force|Out-Null
    }
    It 'preserves configured boundaries and defaults to stable: <Version> / <Ring>' -ForEach @(
        @{Version='v1.2.3';Ring='production';Expected='v1.2.3'},
        @{Version='v1.2';Ring='production';Expected='v1.2'},
        @{Version='v1.2';Ring='preview';Expected='v1.2'},
        @{Version='v1.2.3-Preview.1';Ring='preview';Expected='v1.2.3'}
    ) {
        @{platform=@{version=$Version;ring=$Ring};site=@{source='site'};delivery=@{}}|ConvertTo-Yaml|Set-Content "$workspace/.OpenGuidePlatform/settings.yaml"
        $selection=& $resolver -WorkspaceRoot $workspace -ReadUpdateSelection
        $selection.Source|Should -Be Production
        $selection.Release|Should -Be $Expected
    }
    It 'applies the configured family to an explicit preview request before code restoration' {
        @{platform=@{version='v1.2';ring='production'};site=@{source='site'};delivery=@{}}|ConvertTo-Yaml|Set-Content "$workspace/.OpenGuidePlatform/settings.yaml"
        $selection=& $resolver -WorkspaceRoot $workspace -ReadUpdateSelection -UpdateRing preview
        $selection.Source|Should -Be Preview
        $selection.Release|Should -Be v1.2
        $launcher=Get-Content "$root/system/OpenGuidePlatform.PowerShell.GuideSiteAdoption/build.ps1" -Raw
        $launcher|Should -Match 'ReadUpdateSelection'
        $launcher|Should -Match '-PlatformRelease \$selection.Release'
    }
    It 'reserves latest-in-ring selection for an explicit ring override of an exact pin' {
        @{platform=@{version='v1.2.3';ring='production'};site=@{source='site'};delivery=@{}}|ConvertTo-Yaml|Set-Content "$workspace/.OpenGuidePlatform/settings.yaml"
        $selection=& $resolver -WorkspaceRoot $workspace -ReadUpdateSelection -UpdateRing production
        $selection.Source|Should -Be Production
        $selection.Release|Should -BeNullOrEmpty
    }
    It 'retains an explicit replacement version instead of the configured pin' {
        @{platform=@{version='v1.2.3';ring='production'};site=@{source='site'};delivery=@{}}|ConvertTo-Yaml|Set-Content "$workspace/.OpenGuidePlatform/settings.yaml"
        $selection=& $resolver -WorkspaceRoot $workspace -ReadUpdateSelection -PlatformRelease v2.2.1
        $selection.Source|Should -Be Production
        $selection.Release|Should -Be v2.2.1
    }
}

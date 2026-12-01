function Get-PlatformCIBuildIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Version,[string]$Ref,[string]$Event,[bool]$IsGitHubActions=$false)
    # Synthetic packages support source validation but can never be published.
    $packageVersion=if($IsGitHubActions -and $Event -eq 'push' -and $Ref -ceq ('refs/tags/v'+$Version) -and -not $Version.Contains('-')){$Version}else{'0.0.0-local'}
    $target=if($packageVersion -ne '0.0.0-local'){'auto'}elseif($Event -eq 'pull_request'){'canary'}else{'preview'}
    [pscustomobject]@{Version=$packageVersion;SampleTarget=$target}
}

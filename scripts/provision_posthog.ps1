param(
  [string]$PostHogBaseUrl = "https://posthog-web-analytics-154630058653.us-central1.run.app",
  [string]$AppId = "sin-box-ui",
  [string]$ProjectName = "SingBox UI",
  [string]$GithubRepo = "gansxx/sin_box_ui",
  [string]$WorkerName = "sin-box-ui-analytics"
)

$ErrorActionPreference = "Stop"

# Read control-plane MCP API key strictly from environment (never committed or echoed)
$mcpKey = $env:POSTHOG_MCP_KEY
if ([string]::IsNullOrWhiteSpace($mcpKey)) {
  throw "Set `$env:POSTHOG_MCP_KEY first (control-plane key for /mcp/projects). Nothing is written to disk."
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$WorkerDir = Join-Path $RepoRoot "cloudflare-analytics-proxy"
$CfBin = "g:\Project\web_mix_project\cf-d1-auth\node_modules\cf\bin\cf"

$rpcBody = @{
  jsonrpc = "2.0"
  id      = 1
  method  = "tools/call"
  params  = @{
    name      = "create_project"
    arguments = @{
      name                  = $ProjectName
      app_id                = $AppId
      description           = "SingBox UI cross-platform Flutter client (Windows & Android)"
      github_repo           = $GithubRepo
      default_branch        = "main"
      create_default_survey = $true
    }
  }
} | ConvertTo-Json -Depth 6

Write-Host "Calling POST $PostHogBaseUrl/mcp/projects (create_project)..."
$resp = Invoke-RestMethod -Method Post `
  -Uri "$PostHogBaseUrl/mcp/projects" `
  -Headers @{
    "Content-Type" = "application/json"
    "X-API-Key"    = $mcpKey
  } `
  -Body $rpcBody

$textPayload = $resp.result.content[0].text
$parsed = $textPayload | ConvertFrom-Json
$projectId = $parsed.project.id
$projectToken = $parsed.project.project_token
$phk = $parsed.credentials.ingest_api_key

if ([string]::IsNullOrWhiteSpace($phk)) {
  throw "create_project did not return credentials.ingest_api_key. Response summary: project=$($parsed.project.id)"
}

Write-Host "Created PostHog project id=$projectId token=$projectToken (app_id=$AppId, survey=$($parsed.survey.id))"
Write-Host "Binding project-scoped phk_ key to Cloudflare Worker '$WorkerName'..."

$tmpSecretFile = Join-Path $env:TEMP ("phk_" + [Guid]::NewGuid().ToString("N") + ".json")
try {
  @{ POSTHOG_INGEST_API_KEY = $phk } | ConvertTo-Json | Set-Content -Path $tmpSecretFile -Encoding UTF8 -NoNewline
  $nmLink = Join-Path $WorkerDir "node_modules"
  $createdJunction = $false
  if (-not (Test-Path $nmLink)) {
    New-Item -ItemType Junction -Path $nmLink -Target "g:\Project\web_mix_project\cf-d1-auth\node_modules" | Out-Null
    $createdJunction = $true
  }
  Push-Location $WorkerDir
  try {
    $env:PATH = "G:\soft_language\node_js;$env:PATH"
    $env:NODE_OPTIONS = "--experimental-strip-types"
    & node $CfBin deploy --secrets-file $tmpSecretFile
    if ($LASTEXITCODE -ne 0) {
      throw "cf deploy failed with exit code $LASTEXITCODE"
    }
  } finally {
    Pop-Location
    if ($createdJunction -and (Test-Path $nmLink)) {
      [System.IO.Directory]::Delete($nmLink)
    }
  }
} finally {
  if (Test-Path $tmpSecretFile) { Remove-Item -Force $tmpSecretFile }
  $phk = $null
}

Write-Host "Verifying proxy /health..."
Invoke-RestMethod -Uri "https://$WorkerName.tesssuunmao.workers.dev/health"
Write-Host "Done! Note: phk_ key was bound directly as a Worker secret and never saved in the repo."

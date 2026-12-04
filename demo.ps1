<#
  Lab 5 demo - run from the repo root:   .\demo.ps1
  Pauses between steps and prints what to SAY.
    -NoPause       run straight through (rehearsal / testing)
    -Quick         fallback if there is no internet: change the version with `kubectl set env`
                   (no new image, no pipeline). Default = full CI/CD path.
  Default path: bump the version in backend/app.py, commit, push -> GitHub Actions builds a new
  image tagged with the commit SHA and the self-hosted runner rolls it out.
  Needs: Minikube running, `run.cmd` of the runner running, internet, gh logged in.
#>
param([switch]$NoPause, [switch]$Quick)
$ErrorActionPreference = "Continue"

function Say($t)  { Write-Host "  SAY: $t" -ForegroundColor Yellow }
function Run($c)  { Write-Host "`n> $c" -ForegroundColor Cyan; Invoke-Expression $c }
function Step($n, $title, $say) {
  Write-Host "`n==================== STEP $n - $title ====================" -ForegroundColor Green
  foreach ($s in $say) { Say $s }
  if (-not $NoPause) { Read-Host "`n  [Enter to run]" | Out-Null }
}
# --- helper windows: started by this script, tracked by PID, and the ONLY processes it ever stops ---
$script:Helpers = @()
function Start-Helper($argList) {
  $p = Start-Process powershell -ArgumentList $argList -PassThru
  $script:Helpers += $p
}
function Stop-Helpers {
  foreach ($p in $script:Helpers) {
    try {
      if ($p.HasExited) { continue }
      # Safety net: never touch anything that looks like the GitHub runner.
      $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)" -ErrorAction SilentlyContinue).CommandLine
      if ($cmd -match 'Runner\.|actions-runner|run\.cmd') { Write-Host "  (skipping PID $($p.Id): looks like the runner)" -ForegroundColor Red; continue }
      taskkill /PID $p.Id /T /F 2>&1 | Out-Null     # /T = only this window's own children (e.g. the minikube tunnel)
    } catch {}
  }
  $script:Helpers = @()
}
function Pause-Demo { if (-not $NoPause) { Read-Host "`n  [Enter for next step]" | Out-Null } }

# ---------------------------------------------------------------- preflight
# The pipeline path needs the self-hosted runner. If it is offline the deploy job just queues
# (it once waited 15 minutes), so fail fast here instead.
if (-not $Quick) {
  $repo = gh repo view --json nameWithOwner -q .nameWithOwner 2>$null
  if ($LASTEXITCODE -ne 0 -or -not $repo) {
    Write-Host "STOP: cannot read the GitHub repo with gh. Run 'gh auth status' and check you are logged in." -ForegroundColor Red
    exit 1
  }
  # No double quotes inside the jq filter: Windows PowerShell 5.1 strips them when calling native programs.
  $rows = gh api "repos/$repo/actions/runners" --jq '.runners[] | [.name, .status] | @tsv' 2>$null
  $apiExit = $LASTEXITCODE
  $online = @($rows | Where-Object { $_ -match "`tonline$" } | ForEach-Object { ($_ -split "`t")[0] })
  if ($apiExit -ne 0) {
    Write-Host "STOP: could not query the runners of $repo (gh api failed). Check internet and 'gh auth status'." -ForegroundColor Red
    exit 1
  }
  if ($online.Count -eq 0) {
    Write-Host "STOP: no self-hosted runner is ONLINE for $repo." -ForegroundColor Red
    Write-Host "      The deploy job would wait in the queue until a runner appears." -ForegroundColor Red
    Write-Host "      Start it in a PowerShell window:   cd C:/actions-runner ; ./run.cmd" -ForegroundColor Yellow
    Write-Host "      (wait for 'Listening for Jobs'), then re-run this script." -ForegroundColor Yellow
    Write-Host "      No internet or no runner? Use the fallback:   .\demo.ps1 -Quick" -ForegroundColor Yellow
    exit 1
  }
  Write-Host "Preflight OK: runner online ($($online -join ', '))." -ForegroundColor Green
}

try {
# ---------------------------------------------------------------- 0
Step 0 "State of the cluster" @(
  "3 tiers, each its own Deployment + Service: frontend (nginx+React), backend (Flask), postgres.",
  "Only the frontend is exposed (NodePort). Backend and DB are ClusterIP: internal only.",
  "Postgres has a PVC, so its data outlives the pod.")
Run "kubectl get deploy,pods,svc,pvc"
Pause-Demo

# ---------------------------------------------------------------- 1
Step 1 "Access through the frontend Service" @(
  "The frontend Service is a NodePort. With the Docker driver on Windows, minikube opens a tunnel and gives a local URL.",
  "A new window opens with the URL: open it in the browser and add a task.",
  "The browser only talks to nginx; nginx proxies /api to the backend Service. That's why there is no CORS and no API URL in the build.")
Start-Helper @("-NoExit","-Command","`$Host.UI.RawUI.WindowTitle='DEMO helper - app URL (closed automatically)'; minikube service frontend --url")
Write-Host "  (copy the http://127.0.0.1:xxxxx URL from the new window; it is closed automatically at the end)" -ForegroundColor DarkGray
Pause-Demo

# ---------------------------------------------------------------- 2
Step 2 "Scaling" @(
  "One command changes the desired replica count; the Deployment controller creates the missing pods.",
  "The backend Service load-balances across all ready pods. The backend is stateless, so scaling is safe; Postgres stays at 1 replica on purpose.")
Run "kubectl scale deployment backend --replicas=3"
Run "kubectl rollout status deployment/backend --timeout=120s"
Run "kubectl get pods -l app=backend -o wide"
Run "kubectl get endpointslices -l kubernetes.io/service-name=backend"
Say "3 pod IPs behind one Service name."
Pause-Demo

# ---------------------------------------------------------------- 3
Step 3 "Self-healing" @(
  "I kill a backend pod by hand, simulating a crash.",
  "The ReplicaSet notices actual (2) != desired (3) and immediately starts a replacement. Nobody intervenes.",
  "Meanwhile the Service stops sending traffic to the dead pod, so the app stays up.")
$victim = kubectl get pod -l app=backend -o jsonpath='{.items[0].metadata.name}'
Run "kubectl delete pod $victim --wait=false"
1..6 | ForEach-Object { Start-Sleep 2; Write-Host "`n--- t+$($_*2)s" -ForegroundColor DarkGray; kubectl get pods -l app=backend }
Say "Same count again, a new pod name and a young AGE."
Pause-Demo

# ---------------------------------------------------------------- 4
# Current version = default in backend/app.py (what the cluster runs now); next = current + 1.
$verMatch = Select-String -Path backend\app.py -Pattern 'APP_VERSION", "v(\d+)"'
$cur = [int]$verMatch.Matches[0].Groups[1].Value; $nxt = $cur + 1
Step 4 "Rolling update with zero downtime" @(
  "A second window will call /api/health twice a second through the real path (frontend Service -> nginx -> backend Service), from a separate probe pod and print the version.",
  "Then I change the version v$cur -> v$nxt. Because maxUnavailable=0 and maxSurge=1, Kubernetes starts one new pod, waits for its readiness probe, only then removes an old one.",
  "Watch the second window: v$cur switches to v$nxt and there is no ERROR line.")
# Dedicated probe pod (not part of any Deployment) so it survives frontend/backend rollouts.
kubectl get pod probe *> $null
if ($LASTEXITCODE -ne 0) {
  kubectl run probe --image=nginx:alpine --image-pull-policy=IfNotPresent --restart=Never --command -- sleep 86400 | Out-Null
  kubectl wait --for=condition=Ready pod/probe --timeout=90s | Out-Null
}
$watcher = Join-Path $env:TEMP "lab5-watch.ps1"
@"
`$Host.UI.RawUI.WindowTitle = 'DEMO helper - health loop (closed automatically)'
`$ok=0; `$err=0; `$start=`$null
Write-Host 'Calling /api/health every 0.5s (frontend Service -> nginx -> backend Service). Ctrl+C to stop.' -ForegroundColor Cyan
while (`$true) {
  `$r = kubectl exec probe -- wget -q -T 2 -O - http://frontend/api/health 2>`$null
  if (`$LASTEXITCODE -eq 0 -and `$r) {
    `$v = (`$r | ConvertFrom-Json).version; `$ok++
    if (-not `$start) { `$start = `$v }
    `$c = if (`$v -eq `$start) {'Yellow'} else {'Green'}
    `$l = ("{0}  version={1}   ok={2} errors={3}" -f (Get-Date -f HH:mm:ss.f), `$v, `$ok, `$err)
    Write-Host `$l -ForegroundColor `$c; Add-Content `$env:TEMP\lab5-watch.log `$l
  } else { `$err++; `$l = ("{0}  ERROR   ok={1} errors={2}" -f (Get-Date -f HH:mm:ss.f), `$ok, `$err); Write-Host `$l -ForegroundColor Red; Add-Content `$env:TEMP\lab5-watch.log `$l }
  Start-Sleep -Milliseconds 500
}
"@ | Set-Content -Path $watcher -Encoding ASCII
Start-Helper @("-NoExit","-ExecutionPolicy","Bypass","-File",$watcher)
Start-Sleep 5

if (-not $Quick) {
  Say "The lab says: change the backend IMAGE and redeploy. I change the code (version v$cur -> v$nxt), commit and push."
  Say "GitHub Actions runs the tests, builds a NEW image tagged with the commit SHA, pushes it, and the self-hosted runner rolls it out."
  $txt = [IO.File]::ReadAllText("$PWD\backend\app.py")
  $txt = $txt -replace ('APP_VERSION", "v' + $cur + '"'), ('APP_VERSION", "v' + $nxt + '"')
  [IO.File]::WriteAllText("$PWD\backend\app.py", $txt, (New-Object Text.UTF8Encoding($false)))
  Run "git diff --stat"
  Run "git commit -am 'demo: backend version v$nxt'"
  Run "git push origin main"
  Start-Sleep 6
  $id = gh run list --limit 1 --json databaseId -q '.[0].databaseId'
  Run "gh run watch $id --exit-status"
  Say "Pipeline done: tests, build+push, deploy. Now the rollout itself:"
} else {
  Say "Fallback without internet: same effect on the Service, but no new image (env var only)."
  Run "kubectl set env deployment/backend APP_VERSION=v$nxt"
  Run "kubectl annotate deployment/backend kubernetes.io/change-cause='version v$nxt (set env)' --overwrite"
}
Run "kubectl rollout status deployment/backend --timeout=180s"
$revNew = kubectl get deploy backend -o jsonpath="{.metadata.annotations['deployment\.kubernetes\.io/revision']}"
Run "kubectl get deploy backend -o custom-columns=IMAGE:.spec.template.spec.containers[0].image"
Run "kubectl get pods -l app=backend"
Say "Look at the other window: version flipped to the new one, error counter still 0."
Pause-Demo

Step 5 "Rollout history and undo" @(
  "Kubernetes keeps each ReplicaSet as a revision. history lists them.",
  "undo is a rollback: the same rolling mechanism in reverse, again with no downtime. Version goes back to v$cur.")
Run "kubectl rollout history deployment/backend"
Run "kubectl rollout undo deployment/backend"
Say "The warning about last-applied-configuration is harmless: undo changes the live Deployment but not the annotation kubectl apply keeps. The next pipeline run re-applies the manifests from git, which restores consistency."
Run "kubectl rollout status deployment/backend --timeout=180s"
Run "kubectl rollout history deployment/backend"
Say "Window 2 shows the new version going back to the old one, still zero errors."
Pause-Demo

Step 6 "Back to the git state" @(
  "After the undo the cluster runs the OLD image, but git (the source of truth) says new. I roll forward again so cluster == git.",
  "That is also why in real life you fix forward with a commit rather than only undoing by hand.")
if ($Quick) { Run "kubectl set env deployment/backend APP_VERSION-" }
else        { Run "kubectl rollout undo deployment/backend --to-revision=$revNew" }
Run "kubectl scale deployment backend --replicas=2"
Run "kubectl rollout status deployment/backend --timeout=180s"
Run "kubectl get deploy backend -o custom-columns=IMAGE:.spec.template.spec.containers[0].image,READY:.status.readyReplicas"
Run "kubectl delete pod probe --wait=false"
Run "kubectl get pods"
Write-Host "Demo finished. The two helper windows (URL + health loop) were opened by this script and will be closed by it." -ForegroundColor Green
Write-Host "Never press Ctrl+C or close the RUNNER window (run.cmd)." -ForegroundColor Yellow
if (-not $NoPause) { Read-Host "  [Enter to close the helper windows]" | Out-Null }
} finally {
  Stop-Helpers      # also runs on Ctrl+C / errors; kills only the PIDs recorded by Start-Helper
}

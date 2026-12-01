<#
  Lab 5 demo - run from the repo root:   .\demo.ps1
  Pauses between steps and prints what to SAY.
    -NoPause       run straight through (rehearsal / testing)
    -ViaPipeline   do the rolling update by changing the manifest + git push (full CI/CD path)
                   default is `kubectl set env`, which is instant and safe on stage
  Needs: Minikube running, app deployed, the self-hosted runner only for -ViaPipeline.
#>
param([switch]$NoPause, [switch]$ViaPipeline)
$ErrorActionPreference = "Continue"

function Say($t)  { Write-Host "  SAY: $t" -ForegroundColor Yellow }
function Run($c)  { Write-Host "`n> $c" -ForegroundColor Cyan; Invoke-Expression $c }
function Step($n, $title, $say) {
  Write-Host "`n==================== STEP $n - $title ====================" -ForegroundColor Green
  foreach ($s in $say) { Say $s }
  if (-not $NoPause) { Read-Host "`n  [Enter to run]" | Out-Null }
}
function Pause-Demo { if (-not $NoPause) { Read-Host "`n  [Enter for next step]" | Out-Null } }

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
Start-Process powershell -ArgumentList "-NoExit","-Command","minikube service frontend --url"
Write-Host "  (copy the http://127.0.0.1:xxxxx URL from the new window)" -ForegroundColor DarkGray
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
Step 4 "Rolling update with zero downtime" @(
  "A second window will call /api/health twice a second through the real path (nginx -> backend Service) and print the version.",
  "Then I change the version v1 -> v2. Because maxUnavailable=0 and maxSurge=1, Kubernetes starts one new pod, waits for its readiness probe, only then removes an old one.",
  "Watch the second window: v1 switches to v2 and there is no ERROR line.")
$fe = kubectl get pod -l app=frontend -o jsonpath='{.items[0].metadata.name}'
$watcher = Join-Path $env:TEMP "lab5-watch.ps1"
@"
`$ok=0; `$err=0
Write-Host 'Calling /api/health every 0.5s (via nginx -> backend Service). Ctrl+C to stop.' -ForegroundColor Cyan
while (`$true) {
  `$r = kubectl exec $fe -- wget -q -T 2 -O - http://127.0.0.1/api/health 2>`$null
  if (`$LASTEXITCODE -eq 0 -and `$r) {
    `$v = (`$r | ConvertFrom-Json).version; `$ok++
    `$c = if (`$v -eq 'v1') {'Yellow'} else {'Green'}
    `$l = ("{0}  version={1}   ok={2} errors={3}" -f (Get-Date -f HH:mm:ss.f), `$v, `$ok, `$err)
    Write-Host `$l -ForegroundColor `$c; Add-Content `$env:TEMP\lab5-watch.log `$l
  } else { `$err++; `$l = ("{0}  ERROR   ok={1} errors={2}" -f (Get-Date -f HH:mm:ss.f), `$ok, `$err); Write-Host `$l -ForegroundColor Red; Add-Content `$env:TEMP\lab5-watch.log `$l }
  Start-Sleep -Milliseconds 500
}
"@ | Set-Content -Path $watcher -Encoding ASCII
Start-Process powershell -ArgumentList "-NoExit","-ExecutionPolicy","Bypass","-File",$watcher
Start-Sleep 5

if ($ViaPipeline) {
  Say "Full CI/CD path: edit the manifest, commit, push; GitHub Actions builds, pushes and deploys."
  (Get-Content k8s\backend-deployment.yaml -Raw) -replace '(name: APP_VERSION\s*,?\s*value:\s*)v1','${1}v2' | Set-Content k8s\backend-deployment.yaml -NoNewline
  Run "git diff --stat"
  Run "git commit -am 'demo: backend version v2'"
  Run "git push origin main"
  Run "gh run watch --exit-status"
} else {
  Run "kubectl set env deployment/backend APP_VERSION=v2"
}
Run "kubectl annotate deployment/backend kubernetes.io/change-cause='version v2' --overwrite"
Run "kubectl rollout status deployment/backend --timeout=180s"
Run "kubectl get pods -l app=backend"
Say "Look at the other window: version flipped to v2, error counter still 0."
Pause-Demo

Step 5 "Rollout history and undo" @(
  "Kubernetes keeps each ReplicaSet as a revision. history lists them.",
  "undo is a rollback: the same rolling mechanism in reverse, again with no downtime. Version goes back to v1.")
Run "kubectl rollout history deployment/backend"
Run "kubectl rollout undo deployment/backend"
Run "kubectl rollout status deployment/backend --timeout=180s"
Run "kubectl rollout history deployment/backend"
Say "Window 2 shows v2 -> v1, still zero errors."
Pause-Demo

Step 6 "Clean up" @("Back to the normal 2 replicas.")
Run "kubectl scale deployment backend --replicas=2"
Run "kubectl rollout status deployment/backend --timeout=120s"
Run "kubectl get pods"
if ($ViaPipeline) { Write-Host "`nViaPipeline: git still says v2. Run: git revert HEAD ; git push  (or leave it)" -ForegroundColor Yellow }
Write-Host "`nClose the two extra windows (Ctrl+C). Demo finished." -ForegroundColor Green

# Manual deployment procedure

Used as the "Manual" baseline in the capstone experiments.
Every run must follow these steps exactly, in this order.

## Preconditions
- `capstone-app` working tree is clean (`git status`)
- Logged in to GHCR (`docker login ghcr.io`)
- `app-manual` namespace is healthy (`kubectl get pods -n app-manual`)
- No other workloads on the server: `docker ps` is empty and the server has been up for at least 5 minutes (both timers check this)
- Node IP matches the current Wi-Fi address: compare `ip -4 -o addr show wlp2s0` with `kubectl get node mvlab -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'`; if they differ, run `sudo systemctl restart k3s` and wait until the node is `Ready`
- Record `free -m` (memory and swap) before each series
- Network check before each run: `~/bin/netcheck.sh` must show ping below 50 ms (shared home connection); otherwise wait and check again


## Steps

1. **Build**
   ```bash
   cd ~/capstone/capstone-app
   docker build -t ghcr.io/inesmo-minyard/capstone-app:<VERSION> \
     --build-arg APP_VERSION=<VERSION> \
     --label org.opencontainers.image.revision=$(git rev-parse HEAD) .
   ```
2. **Push**
   ```bash
   docker push ghcr.io/inesmo-minyard/capstone-app:<VERSION>
   ```
3. **Edit manifest**: set `image:` to `<VERSION>` in `~/capstone/k8s-manual/deployment.yaml`
4. **Apply**
   ```bash
   kubectl apply -f ~/capstone/k8s-manual/deployment.yaml
   ```
5. **Wait until ready** (measured automatically by the timer script)
6. **Record**
   ```bash
   cd ~/capstone/k8s-manual
   git commit -am "Deploy <VERSION>"
   git push
   ```

## Definition of done
`kubectl rollout status` succeeds **and** the Service returns the new version.

## Rollback
Use when a release is bad (rollout does not finish, readiness fails, wrong behaviour).
`<PREVIOUS>` is the last good version (`git log --oneline -5`).
If `kubectl apply` was rejected, nothing reached the cluster: only fix the file (step 3).

1. **Undo in the cluster**
   ```bash
   kubectl rollout undo deployment/capstone-app -n app-manual
   ```
2. **Wait until ready**
   ```bash
   kubectl rollout status deployment/capstone-app -n app-manual --timeout=300s
   ```
3. **Fix the manifest**: set `image:` back to `<PREVIOUS>` in `deployment.yaml`.
   Without this step the cluster and the file differ (drift), and the next `kubectl apply` deploys the bad release again.
4. **Check for drift and record**
   ```bash
   kubectl diff -f ~/capstone/k8s-manual/deployment.yaml   # no output, exit code 0
   git commit -am "Rollback to <PREVIOUS>"
   git push
   ```

### Definition of done (rollback)
The Service returns `<PREVIOUS>` **and** `kubectl diff` exits with 0.

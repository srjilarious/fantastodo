# Developer tasks. Run `just --list` to see them.

# SSH target for `just deploy`, e.g. root@192.168.1.72. Set it in your shell
# (fish: set -Ux FANTASTODO_DEPLOY_HOST root@192.168.1.72). The host needs
# Docker and the compose project in /opt/fantastodo; for the homelab that is
# homelab-iac's ansible/playbooks/fantastodo.yml (docs/fantastodo.md there).
deploy_host := env("FANTASTODO_DEPLOY_HOST", "")
deploy_dir := "/opt/fantastodo"

# Start Postgres and set up deps, database, seeds and assets
setup:
    docker compose up -d
    mix setup

# Run the dev server (http://localhost:4000)
dev:
    docker compose up -d
    mix phx.server

# Same as `dev`, but inside an IEx console
console:
    docker compose up -d
    iex -S mix phx.server

# Format, compile with warnings as errors, and run the tests
check:
    mix precommit

# Build the image, ship it to the homelab over SSH and restart the app there
deploy:
    #!/usr/bin/env bash
    set -euo pipefail
    host="{{ deploy_host }}"
    if [ -z "$host" ]; then
        echo "Set FANTASTODO_DEPLOY_HOST (e.g. root@192.168.1.72) first." >&2
        exit 1
    fi
    if [ -n "$(git status --porcelain)" ]; then
        echo "Uncommitted changes: commit first, so the image tag matches what was built." >&2
        exit 1
    fi
    sha=$(git rev-parse --short HEAD)
    image="fantastodo:$sha"

    echo "==> Building $image"
    docker build --platform linux/amd64 -t "$image" .

    echo "==> Sending $image to $host"
    docker save "$image" | gzip | ssh "$host" 'gunzip | docker load'

    echo "==> Starting $image"
    ssh "$host" "docker tag $image fantastodo:latest && cd {{ deploy_dir }} && docker compose up -d"

    echo "==> Waiting for the app to answer"
    for _ in $(seq 1 30); do
        if ssh "$host" 'curl -fsS -o /dev/null http://localhost:4000/api/auth/providers'; then
            echo "==> $image is live"
            just deploy-prune
            exit 0
        fi
        sleep 2
    done
    echo "The app did not answer within 60s. Logs:" >&2
    ssh "$host" "cd {{ deploy_dir }} && docker compose logs --tail 50 app" >&2
    exit 1

# Point the homelab back at an earlier image (a git sha from `just deploy-images`)
deploy-rollback sha:
    ssh {{ deploy_host }} "docker tag fantastodo:{{ sha }} fantastodo:latest && cd {{ deploy_dir }} && docker compose up -d"

# List the images on the homelab, newest first
deploy-images:
    ssh {{ deploy_host }} "docker images fantastodo"

# Show the app's logs on the homelab
deploy-logs:
    ssh {{ deploy_host }} "cd {{ deploy_dir }} && docker compose logs --tail 200 -f app"

# Delete all but the 5 newest images on the homelab (keeps rollbacks cheap)
deploy-prune:
    ssh {{ deploy_host }} "docker images fantastodo --format '{{{{.Tag}}' | grep -vx latest | tail -n +6 | sed 's/^/fantastodo:/' | xargs -r docker rmi"

# Deploy to Fly (the old host, before the homelab)
deploy-fly:
    fly deploy

# Print a VAPID key pair for browser push (keep it: changing it drops every subscription)
gen-vapid:
    mix run --no-start -e "Fantastodo.Release.gen_vapid()"

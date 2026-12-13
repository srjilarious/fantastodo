# Developer tasks. Run `just --list` to see them.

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

# Deploy to Fly
deploy:
    fly deploy

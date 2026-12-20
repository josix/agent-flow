# Finding a Project's Checks

## Documented commands come first

The project knows how it is tested, and a guessed command can pass while the real one fails. Look in this order and
use the first that answers:

1. Instructions for this repository: README, CLAUDE.md, AGENTS.md, CONTRIBUTING
2. CI configuration (`.github/workflows/`, `.gitlab-ci.yml`): what has to pass before a merge
3. Task runners: `package.json` scripts, Makefile, justfile, `tox.ini`, `noxfile.py`
4. The usual command for the language, below

Read a script before you run it. One named "test" or "check" can also deploy, publish or change shared data.

## Fallback commands

| | Signs | Tests | Types | Lint | Build |
|---|---|---|---|---|---|
| Node.js | `package.json` | `npm test` | `npx --no-install tsc --noEmit` (`tsconfig.json`) | `npx --no-install eslint .` (ESLint config) | `npm run build` (if defined) |
| Python | `pyproject.toml`, `setup.py` | `pytest` | `mypy .` or `pyright` (if configured) | `ruff check .` or `flake8` (if configured) | `python -m build` (if it is published) |
| Go | `go.mod` | `go test ./...` | `go vet ./...` | `golangci-lint run` (if configured) | `go build ./...` |
| Rust | `Cargo.toml` | `cargo test` | `cargo check` | `cargo clippy` | `cargo build` |
| Java | `pom.xml`, `build.gradle` | `mvn test`, `./gradlew test` | the build compiles | `checkstyle` (if configured) | `mvn package`, `./gradlew build` |

- Use the package manager of the lockfile (`pnpm-lock.yaml`, `yarn.lock`, `bun.lock`, `uv.lock`, `poetry.lock`), and
  run Python tools in the project's own environment (`uv run`, `poetry run`, `.venv/bin/`).
- `--no-install` matters: plain `npx` downloads a missing tool, maybe in a version the project doesn't use.
- In a monorepo, run the checks of every changed package and of the packages that depend on it. Say which
  packages you checked.
- Don't use watch or fix modes. The first never ends, and the second changes the code under review.

## Configured, missing, or not there

A configuration file, script or CI step for a check means the project configures it. That decides how to report a
check you can't run:

| Situation | Status |
|---|---|
| The project has no such check | `not_configured` |
| Configured, but the tool isn't installed | `tool_missing`, naming the tool and the usual install command |
| Installed, but the environment is wrong (interpreter version, unreachable service) | `env_blocked`, with the command and exact error line |
| It ran, but no test was collected | `not_run`, with the output |

Don't install a missing tool, swap it for another one, or drop the check with a warning. Installing changes the
user's environment, and a dropped check would look like a pass. `tool_missing` ends the run as `unverified`, and the
user decides whether to install it.

In the workflow, `scripts/workdir-probe.sh` also guesses from file names which checks are configured. If it found
tests and the report says `not_configured`, that answer isn't accepted. For types, lint and build, a difference is
only a caveat.

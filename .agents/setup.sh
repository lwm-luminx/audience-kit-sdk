#!/usr/bin/env bash
set -euo pipefail

sed -i '/case \$- in/,/esac/d' ~/.bashrc 2>/dev/null || true
LINE='export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"'
grep -qxF "$LINE" ~/.bashrc || echo "$LINE" >> ~/.bashrc
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"

if ! command -v mise >/dev/null 2>&1; then
  curl -fsSL https://mise.run | sh
fi
mise settings set idiomatic_version_file_enable_tools ruby,node,bun
mise use -g ruby@4.0.7 java@temurin-25
JAVA_LINE='export JAVA_HOME="$(mise where java)"'
grep -qxF "$JAVA_LINE" ~/.bashrc || echo "$JAVA_LINE" >> ~/.bashrc
export JAVA_HOME="$(mise where java)"

(cd php && composer install --no-interaction --no-progress)
(cd node && npm ci --no-audit --no-fund)
(cd python && uv venv --allow-existing && uv pip install --python .venv/bin/python -e ".[dev]")
(cd ruby && (bundle check >/dev/null 2>&1 || bundle install --jobs=4))
(cd rust && cargo fetch)

mkdir -p "$HOME/.gradle/init.d"
cat <<'EOF' > "$HOME/.gradle/init.d/maven-mirror.gradle"
def mirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2"
def rewriteRepos = { RepositoryHandler repos ->
    repos.all { ArtifactRepository repo ->
        if (repo instanceof MavenArtifactRepository) {
            def url = repo.url.toString()
            if (url.startsWith("https://repo.maven.apache.org/maven2") || url.startsWith("https://repo1.maven.org/maven2")) {
                repo.url = mirrorUrl
            }
        }
    }
}
gradle.settingsEvaluated { settings ->
    rewriteRepos(settings.pluginManagement.repositories)
    rewriteRepos(settings.dependencyResolutionManagement.repositories)
}
allprojects {
    buildscript {
        rewriteRepos(repositories)
    }
    rewriteRepos(repositories)
}
EOF

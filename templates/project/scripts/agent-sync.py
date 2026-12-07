#!/usr/bin/env python3
"""Regenerate the service card in AGENTS.md from what is actually in the repo.

Detects build tools, languages, modules, datastores/brokers, Make targets and CI
workflows, then rewrites the block between
    <!-- AUTO:BEGIN service-card --> and <!-- AUTO:END service-card -->

    scripts/agent-sync.py           rewrite the block
    scripts/agent-sync.py --check   exit 1 if the block is stale (for CI / pre-push)
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(subprocess.run(["git", "rev-parse", "--show-toplevel"],
                                   capture_output=True, text=True).stdout.strip() or ".")
AGENTS = ROOT / "AGENTS.md"
BEGIN, END = "<!-- AUTO:BEGIN service-card -->", "<!-- AUTO:END service-card -->"
SKIP = {".git", "node_modules", "target", "build", "dist", "vendor", ".venv", "venv", "__pycache__", ".claude", ".husky"}

BUILD_FILES = {
    "pom.xml": ("Java/Kotlin", "Maven", "./mvnw -q -pl module-name test -Dtest=ClassName"),
    "build.gradle": ("Java/Kotlin", "Gradle", "./gradlew :module:test --tests ClassName"),
    "build.gradle.kts": ("Java/Kotlin", "Gradle", "./gradlew :module:test --tests ClassName"),
    "pyproject.toml": ("Python", "pyproject", "pytest -k test_name"),
    "requirements.txt": ("Python", "pip", "pytest -k test_name"),
    "package.json": ("TypeScript/JavaScript", "npm", "npm test -- -t 'test name'"),
    "go.mod": ("Go", "go modules", "go test ./pkg/... -run TestName"),
    "composer.json": ("PHP", "Composer", "vendor/bin/phpunit --filter testName"),
    "Cargo.toml": ("Rust", "Cargo", "cargo test test_name"),
}
TECH = {  # dependency keyword -> label
    "postgres": "PostgreSQL", "psycopg": "PostgreSQL", "\"pg\":": "PostgreSQL", "mysql": "MySQL", "mariadb": "MySQL",
    "mongo": "MongoDB", "redis": "Redis", "lettuce": "Redis", "kafka": "Kafka",
    "amqp": "RabbitMQ", "rabbit": "RabbitMQ", "sqs": "SQS", "temporal": "Temporal",
    "elasticsearch": "Elasticsearch", "opensearch": "OpenSearch", "dynamodb": "DynamoDB",
    "grpc": "gRPC", "graphql": "GraphQL", "flyway": "Flyway", "liquibase": "Liquibase",
    "alembic": "Alembic", "opentelemetry": "OpenTelemetry", "resilience4j": "Resilience4j",
    "testcontainers": "Testcontainers", "spring-boot": "Spring Boot", "fastapi": "FastAPI",
    "django": "Django", "express": "Express", "nestjs": "NestJS", "laravel": "Laravel",
}


def walk(max_depth=3):
    def rec(d, depth):
        for p in sorted(d.iterdir()):
            if p.name in SKIP or p.name.startswith(".") and p.is_dir():
                continue
            yield p
            if p.is_dir() and depth < max_depth:
                yield from rec(p, depth + 1)
    yield from rec(ROOT, 1)


def detect():
    builds, modules, deps_text = [], [], ""
    for p in walk():
        if p.is_file() and p.name in BUILD_FILES:
            rel = p.parent.relative_to(ROOT).as_posix()
            rel = "" if rel == "." else rel
            builds.append((rel or ".", p.name))
            if rel:
                modules.append(rel)
            try:
                deps_text += p.read_text(errors="ignore").lower()
            except OSError:
                pass
    langs = sorted({BUILD_FILES[b][0] for _, b in builds})
    tools = sorted({BUILD_FILES[b][1] for _, b in builds})
    single_test = sorted({BUILD_FILES[b][2] for _, b in builds})
    tech = sorted({label for key, label in TECH.items() if key in deps_text})

    versions = []
    if (ROOT / "pom.xml").exists():
        m = re.search(r"<java.version>([^<]+)<", (ROOT / "pom.xml").read_text(errors="ignore"))
        if m:
            versions.append(f"Java {m.group(1)}")
    if (ROOT / "go.mod").exists():
        m = re.search(r"^go (\S+)", (ROOT / "go.mod").read_text(), re.M)
        if m:
            versions.append(f"Go {m.group(1)}")
    if (ROOT / "package.json").exists():
        try:
            eng = json.loads((ROOT / "package.json").read_text()).get("engines", {})
            if "node" in eng:
                versions.append(f"Node {eng['node']}")
        except ValueError:
            pass
    if (ROOT / "pyproject.toml").exists():
        m = re.search(r'requires-python\s*=\s*"([^"]+)"', (ROOT / "pyproject.toml").read_text())
        if m:
            versions.append(f"Python {m.group(1)}")

    targets = []
    for mk in ("Makefile",):  # agent.mk targets are already listed in AGENTS.md
        f = ROOT / mk
        if f.exists():
            targets += re.findall(r"^([a-zA-Z0-9_-]+):[^=\n]*?##\s*(.+)$", f.read_text(), re.M)

    wf = ROOT / ".github" / "workflows"
    workflows = sorted(p.stem for p in wf.glob("*.y*ml")) if wf.exists() else []
    runtime = [n for n, f in (("Docker", "Dockerfile"), ("docker-compose", "docker-compose.yml"),
                              ("Helm", "charts"), ("Kubernetes manifests", "k8s")) if (ROOT / f).exists()]
    return langs, tools, versions, tech, modules, single_test, targets, workflows, runtime


def render():
    langs, tools, versions, tech, modules, single_test, targets, workflows, runtime = detect()
    out = ["_Generated by `scripts/agent-sync.py`. Don't edit by hand; run `make agent-sync`._", ""]
    out.append(f"- Languages: {', '.join(langs) or 'not detected'}"
               + (f" ({', '.join(versions)})" if versions else ""))
    out.append(f"- Build: {', '.join(tools) or 'not detected'}")
    if tech:
        out.append(f"- Detected in dependencies: {', '.join(tech)}")
    if runtime:
        out.append(f"- Runtime/packaging: {', '.join(runtime)}")
    if workflows:
        out.append(f"- CI workflows: {', '.join(workflows)}")
    if single_test:
        out.append("- Run one test: " + " · ".join(f"`{c}`" for c in single_test))
    if modules:
        out += ["", "Modules:", "```"] + [f"{m}/" for m in modules[:25]] + ["```"]
    if targets:
        out += ["", "Make targets:", ""] + [f"- `make {t}`: {d.strip()}" for t, d in targets[:30]]
    return "\n".join(out)


def main():
    text = AGENTS.read_text()
    if BEGIN not in text or END not in text:
        sys.exit(f"{AGENTS}: missing {BEGIN} / {END} markers")
    head, rest = text.split(BEGIN, 1)
    _, tail = rest.split(END, 1)
    new = f"{head}{BEGIN}\n{render()}\n{END}{tail}"
    if "--check" in sys.argv:
        if new != text:
            sys.exit("AGENTS.md service card is stale: run `make agent-sync` and commit the result")
        print("AGENTS.md service card is up to date")
        return
    if new != text:
        AGENTS.write_text(new)
        print("AGENTS.md service card updated")
    else:
        print("AGENTS.md service card already up to date")


if __name__ == "__main__":
    main()

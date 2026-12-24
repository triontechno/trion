# Lex

Lex is an operating-system project exploring balanced-ternary computing and a polished desktop experience.

The repository has three primary directories —

- build/ — Redox-derived build system, recipes, toolchain setup, and image generation. The build tool's own source belongs in build/code/.
- src/ — actual OS source trees, vendored as ordinary tracked files rather than Git submodules.
- mds/ternary/ — LEX's balanced-ternary core and adaptive binary/ternary runtime components.

Automation lives in .github/ and helper scripts live in scripts/. See mds/architecture/MONOREPO.md for the target layout and migration status. Imported upstream components retain their own licenses and copyright notices.

## Adaptive binary/ternary architecture

- [Lex OS architecture specification](mds/architecture/TRION-ARCHITECTURE.md)
- [Phase 2 implementation plan](mds/phases/Phase%202.md)
- [Phase 2 Stage A specification](mds/phases/Phase%202%20Stage%20A.md)
- [Phase 2 Stage E — Runtime and Platform Integration](mds/phases/Phase%202%20Stage%20E.md)
- [Adaptive representation policy crate](mds/ternary/adaptive/README.md)
- [Platform capability and runtime integration crate](mds/ternary/platform/README.md)
- [Lex boot-time capability service](mds/components/trion-capd/README.md)
- [Boot-time capability integration checker](mds/components/trion-cap-check/README.md)

## Binary/ternary computing

- [Phase 2 Stage B](mds/phases/Phase%202%20Stage%20B.md)
- [Phase 2 Stage C](mds/phases/Phase%202%20Stage%20C.md)
- [Phase 2 Stage D](mds/phases/Phase%202%20Stage%20D.md)
- [Phase 2 Stage G — Direct Executable Engine](mds/phases/Phase%202%20Stage%20G.md)
- [Direct executable engine foundation](mds/ternary/executable/README.md)

## Product requirements and roadmap

- [Cross-platform strengths and corrected trade-offs](mds/architecture/CROSS-PLATFORM-REQUIREMENTS.md)
- [Master roadmap — Phases 1–9](mds/phases/ROADMAP.md)\n- [Phase 9 — Rival other OSs](mds/phases/Phase%209%20-%20Rival%20other%20OSs.md)
- [Phase 7 — Lex Native AI](mds/phases/Phase%207.md)
- [Phase 3 — Core Platform and Hardware Excellence](mds/phases/Phase%203.md)

## Final project phase

- [Phase H — UI / UX / UC](mds/phases/Phase%20H.md)
- [Packed ternary memory crate](mds/ternary/memory/README.md)

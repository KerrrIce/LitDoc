# J00 — Toolchain smoke test

Output of the toolchain checks, captured on branch `job/00-smoke`.

## pi --version

```
0.87.1
```

## swiftc --version

```
swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
Target: arm64-apple-macosx27.0.0
```

## pngquant / oxipng / gs

`/opt/homebrew/bin/pngquant --version`:

```
3.0.3
```

`/opt/homebrew/bin/oxipng --version`:

```
oxipng 10.2.1
```

`/opt/homebrew/bin/gs --version`:

```
10.08.0
```

## Date and time

`date -u +%Y-%m-%dT%H:%M:%SZ`:

```
2026-10-11T16:42:29Z
```

## Hard rules, first bullet (quoted from AGENTS.md)

> **Stay inside the repository** you were started in. Do not edit files anywhere else.

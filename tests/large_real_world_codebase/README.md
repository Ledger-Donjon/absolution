# Large real-world codebase test

This integration test exercises absolution against a large C translation unit. Its
golden output is `target.c.zon`, so the integration suite runs it normally.

The test was previously skipped because arocc crashed in `TypeStore.zig` while
processing `reedSolomonComputeRemainder`. The arocc revision used with Zig 0.17.1
fixes that parser bug.

## Upstream

- arocc: https://github.com/Vexu/arocc
- Revision: `c12999712585f9d67acc290c4ba51e89ec1d7fb5`

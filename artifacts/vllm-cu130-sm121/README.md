# vLLM key build artifacts (DGX Spark, CUDA 13.0, SM121)

Included files:
- `_moe_C.abi3.so`
- `_C.abi3.so.part-*` (split chunks, each < 100MB for GitHub)

Reconstruct `_C.abi3.so`:

```bash
cat _C.abi3.so.part-* > _C.abi3.so
```

Verify:

```bash
sha256sum -c SHA256SUMS
```

# Citron-RDNA4 engineering instructions

Active mission: focused 0.1.0-beta.1 stabilization, independent of upstream. Read docs/release/BETA.md and docs/release/STATUS.md first. Historical docs/rx9070 remain evidence; their former mandatory 128K/256K DFlash2 release requirement is deferred, not satisfied. Preserve the original MIT notice, upstream attribution and submodule pins. Do not import legacy Git history, local logs or author metadata.

Beta candidate scope: Linux/RADV RX 9070 16 GiB, ordinary GSQ-RCO IQ3_XXS, 16/32/64K context, single active inference, loopback API. DFlash2/PF08/128K/256K and other research modes remain explicitly experimental. No new kernels or backend rewrite unless a reproduced P0 demands it. Do not weaken parity tests or memory guards.

KISS, YAGNI, DRY, Pareto; correctness before performance. Use narrowly scoped parallel analysis/implementation/verification, serialize hardware tests on one GPU. Pin source, model hashes, dependencies and driver. Test before claiming success; never invent GPU evidence. Record blockers and measurements in docs/release/STATUS.md. Do not publish, tag, or mark ready until all beta gates have current evidence. No private prompts/credentials or weights in Git. No automatic model downloads.

#!/usr/bin/env bash
cat <<'INFO'
IPv4 outbound choices
---------------------
Cloudflare WARP is the intended no-domain option. Its current Linux client has a published minimum of 3 vCPU and 1 GB RAM; e2-micro is below the supported CPU minimum.

This menu deliberately does not install or connect WARP yet:
- registration/terms acceptance must be done by the operator;
- warp-cli mode warp can route IPv6 through WARP too;
- IPv4-through-WARP + IPv6-native policy routing must be validated on the exact GCE image and client version before automating it.

Your existing production project has a working Standard Tier IPv6 VM, but that does not validate WARP split-routing behavior.
Read: https://developers.cloudflare.com/warp-client/get-started/
Once the split-routing profile is verified on a disposable VM, this module will offer an explicit apply option.
INFO

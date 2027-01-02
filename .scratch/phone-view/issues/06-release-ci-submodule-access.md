# 06: 发版流水线能拉到私有的 remote-link

Status: ready-for-human

**用户要做:** 给 `remote-link` 仓库加一个只读 deploy key,私钥存进 Pulse 仓库的 Actions secret;随后 agent 改 `.github/workflows/release.yml` 在检出时用它。

**约束:** 01 合进 develop 后、本票完成前,**不能把 develop 推到 main**,否则发版构建失败。

**验收:** `gh workflow run release.yml --ref develop` 构建通过(只构建不发版)。

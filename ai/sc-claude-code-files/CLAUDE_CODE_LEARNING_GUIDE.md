# Claude Code 学习指引（配合本课程）

## 1) 启动方式
在课程仓库目录启动 Claude Code：

```bash
cd /home/lucas/ai/sc-claude-code-files
claude
```

如果你要走本地 bridge（vLLM）：

```bash
cd /home/lucas/ai/claude-code-local-bridge
./start.sh
./claude-local-wrapper.sh
```

## 2) 每节课建议学习流程（20~40 分钟）
1. 先读该课 `README` 或笔记（2~5 分钟）  
2. 让 Claude Code 用“你的话”复述重点（3 分钟）  
3. 让 Claude Code 给一个最小可运行示例（10 分钟）  
4. 自己改 1~2 个参数并观察结果（10 分钟）  
5. 让 Claude Code做一次代码 review（5 分钟）

## 3) 可直接复制的提示词

### A. 快速理解某个目录
```text
请先阅读当前目录文件，告诉我：
1) 这个目录的学习目标
2) 最小可运行示例在哪
3) 我作为初学者最容易踩的三个坑
4) 你建议我先改哪两个参数来建立直觉
```

### B. 让它讲“课程重点 + 可执行动作”
```text
请把这一节内容拆成：
1) 必懂概念（不超过 5 条）
2) 我现在就能做的实践任务（3 条）
3) 每条任务的验收标准
```

### C. 代码实验（推荐）
```text
请在不改变核心逻辑的前提下，给我设计 3 个难度递增的小实验。
每个实验要包含：
- 改哪些文件
- 改哪些参数
- 预期会看到什么现象
- 如果失败，先检查什么
```

### D. 复盘
```text
请根据我刚才做的改动，给我：
1) 哪些地方理解正确
2) 哪些地方我可能只是“跑通了但没理解”
3) 下一步最值得做的一件事
```

## 4) 推荐命令

列出课程文件：
```bash
cd /home/lucas/ai/sc-claude-code-files
find . -maxdepth 2 -type f | sort
```

查看 git 状态：
```bash
git status
```

## 5) 学习建议
- 每节课至少做一次“改参数 -> 观察 -> 解释”的闭环。
- 优先追求“可解释的最小实验”，再追求大而全。
- 卡住时先让 Claude Code 给“最短排障路径（3 步）”。

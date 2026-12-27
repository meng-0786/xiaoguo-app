# 在线仓库订阅索引

在 App「站源模块 → 在线仓库 → 右上角 RSS / 管理订阅源 → 新增订阅源」填写的链接，
可以直接指向一个 `index.json`，也可以填写 GitHub 文件页或仓库主页。

## 最小可用格式

```json
{
  "name": "我的模块仓库",
  "modules": [
    {
      "id": "hanime1",
      "name": "Hanime1",
      "version": "1.1.4",
      "description": "账号登录 · 收藏",
      "url": "https://你的文件地址/Hanime1-1.1.4-fix.zip",
      "adult": true
    }
  ]
}
```

- `url` 也可以是相对索引文件的路径，例如 `modules/hanime1.zip`。
- 也接受 `items` 或直接为数组；`downloadUrl` / `zipUrl` / `zip` 可作为下载地址字段。
- `adult: true` 的模块同内置限制级模块一样，需要资料库开启限制级才显示。
- 支持标准 format 1 模块索引：填写 `repo`、`tag`、`path`、`sha256`
  时，会从 tag 下 `path/manifest.json` 与 `path/main.js` 取文件，校验哈希，
  再组装成标准模块 ZIP；不再把整仓源码包误当模块。
- `name` 是索引名称；「测试连接」在名称输入框为空时自动填入它。
- 订阅源按优先级从大到小加载；停用的源不请求。
- 「参与更新检查」的启用源会用于已装模块的直接更新检查。

## 模块 ZIP 要求

ZIP 根目录需要 `manifest.json` 和入口脚本；格式与现有手动安装模块完全一致。
订阅源只负责提供索引和下载地址，不改变模块内解析逻辑。

## 标准索引示例

```json
{
  "format": 1,
  "modules": [{
    "id": "juzhi4k",
    "name": "橘汁4K",
    "version": "1.1.0",
    "api": 1,
    "repo": "meng-0786/guoapp-mods",
    "tag": "juzhi4k-v1.1.0",
    "path": "juzhi4k",
    "sha256": {
      "manifest.json": "d9730d...",
      "main.js": "f8e19f..."
    }
  }]
}
```

# 中国大陆华为成人智能手表覆盖验收

目标为销量加权覆盖率 60%～70%，最低 50%。以同一时期、同一渠道范围的中国大陆华为成人智能手表售出量为分母。排除手环、儿童表和其他品牌。出货排名仅用于选择测试顺序，不能用来计算零售销量占比。

[Counterpoint 2025 年中国智能手表榜](https://counterpointresearch.com/en/insights/huawei-dominates-china-top-10-best-selling-smartwatch-2025) 结合[排名明细](https://tech.ifeng.com/c/8sGIcpDQPc7)给出以下测试顺序。

| 国内出货排名 | 系列 | 目标工程 | 验收重点 |
| --- | --- | --- | --- |
| 1、2 | GT 5、GT 5 Pro | Lite | API 12 设备上运行 API 10 应用，验证手机转发，排除已知不支持的 iPhone 组合 |
| 3 | D2 | Lite 候选 | 先确认可安装第三方应用和网络权限，再验收窄屏布局 |
| 4 | GT 4 | Lite | API 10 真机联网、滚动、长参数限制 |
| 7 | WATCH 5 | Wearable | API 18，直连登录、受信存储、审批 |
| 8、10 | FIT 4、FIT 4 Pro | Lite | 方屏、配对系统、网络请求 |
| 未用此榜估算 | GT 6 系列、FIT 5 系列、WATCH 6 系列 | 前两者 Lite，后者 Wearable | 新增型号按当期真实销量补测 |

参考[华为对两类穿戴平台的说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/app-debugging-faq-0005/)及[华为 WATCH 5 API 18 说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-releases/overview-510)。目前缺少逐型号销量、手机配对分布和真机记录，不能确认达到门槛。

## 统计方法

使用 `node tests/coverage.mjs /path/to/sales.json`。JSON 包含 period、source、total 和 rows。每行包含 model、firmware、phone、units。phone 表示互斥的配对系统分组，全智能独立使用可填 standalone。不得同时导入系列合计和子型号。没有配对分布时将受限制的组合留作未知。不得以其他品牌销量或全市场出货量代替分母。

只在真实设备上完成签名安装、登录或配对、查看实例消息和任务、确认审批到达服务端、退出后无法继续访问，才能增加 evidence 字段，填写可追溯的验收记录位置。模拟或演示不能计入。不可用组合填写 blocked 为 true，其他未验收部分自动记为未知。统计脚本仅计算输入数据，来源和验收证据需人工复核。验证覆盖率等于有验收证据的销量之和除以总销量。上限仅扣除确认不可用的销量，不代表实际覆盖。

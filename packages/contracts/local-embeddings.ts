// A small offline distributional model. Each row is an authored, tokenized
// observation. Similar vectors come from shared contexts across observations,
// including words that never appear together. No query expansion table.
const observations = `
自行车 骑行 车轮 脚踏 通勤
单车 骑行 车轮 脚踏 城市
bicycle 车轮 骑行 脚踏 cycling
bike cycling 骑行 车轮 脚踏
交通 出行 乘客 城市 通勤
地铁 交通 站台 乘客 通勤 轨道
轻轨 轨道 乘客 站台 交通
subway 乘客 轨道 站台 transport
公交 乘客 站台 交通 城市
巴士 站台 乘客 交通 出行
bus 站台 乘客 交通 transport
汽车 公路 引擎 驾驶 交通
轿车 公路 引擎 驾驶 出行
car 公路 驾驶 引擎 transport
automobile 引擎 公路 驾驶 transport
轮渡 码头 水路 乘客 航线 交通
渡船 水路 码头 航线 乘客
渡轮 乘客 水路 航线 码头
ferry 水路 码头 航线 transport
旅行 行程 景点 住宿 出行
旅游 景点 住宿 行程 目的地
度假 行程 景点 住宿 休息
travel 行程 住宿 景点 trip
vacation 景点 行程 休息 住宿
酒店 住宿 预订 客房 服务
宾馆 客房 预订 住宿 旅客
hotel 住宿 客房 预订 travel
摄影 光圈 快门 画面 镜头
拍照 镜头 光圈 快门 记录
照片 画面 光圈 纪念 镜头
相片 画面 纪念 镜头 记录
photo 画面 纪念 镜头 picture
photography 光圈 快门 镜头 camera
相机 镜头 快门 光圈 设备
手机 通讯 屏幕 应用 设备
智能机 屏幕 通讯 设备 应用
smartphone 通讯 设备 屏幕 mobile
电脑 键盘 屏幕 软件 主机
计算机 软件 主机 键盘 设备
computer 软件 键盘 主机 编程
程序 开发 软件 代码 测试
编程 代码 软件 开发 调试
coding 软件 开发 代码 调试
缺陷 修复 测试 异常 错误
bug 异常 修复 测试 调试
故障 修复 异常 错误 服务
界面 布局 按钮 操作 设计
交互 按钮 操作 反馈 设计 用户
ui 布局 按钮 设计 操作
体验 用户 反馈 操作 设计
ux 反馈 用户 设计 调研
访谈 用户 反馈 调研 问题
调研 访谈 样本 反馈 用户
研究 样本 数据 调研 实验
实验 假设 结果 样本 数据
测试 结果 样本 假设 验证
检索 文档 命中 关键词 查询
搜索 关键词 查询 命中 结果
查找 查询 文档 命中 关键词
search 查询 关键词 结果 命中
笔记 记录 内容 标签 文档
备忘录 记录 标签 文档 提醒
便签 提醒 记录 标签 内容
memo 标签 记录 提醒 内容
写作 文章 灵感 表达 草稿
创作 灵感 作品 表达 草稿
撰写 草稿 文章 内容 表达
writing 表达 文章 草稿 灵感
想法 创意 构思 灵感 方案
点子 构思 灵感 方案 创意
idea 构思 方案 创意 灵感
阅读 书籍 文字 学习 理解
看书 书籍 学习 理解 文字
reading 文字 理解 书籍 学习
复盘 经验 总结 改进 反思
回顾 总结 反思 经验 记录
retrospective 总结 改进 反思 经验
工作 职业 同事 团队 办公
上班 办公 同事 职业 通勤
会议 讨论 同事 团队 议程
开会 同事 讨论 议程 决议
meeting 议程 团队 讨论 同事
计划 目标 安排 进度 时间
规划 目标 进度 安排 方案
日程 时间 目标 安排 提醒
任务 待办 完成 进度 安排
todo 待办 进度 完成 安排
购买 订单 支付 商品 商店
购物 商品 订单 商店 支付
消费 支付 商品 价格 订单
shopping 商店 订单 商品 支付
价格 费用 支付 金额 预算
价钱 预算 费用 金额 商品
成本 金额 预算 费用 计划
便宜 优惠 价格 折扣 省钱
低价 价格 折扣 优惠 活动
早餐 食物 清晨 饮食 餐厅
美食 餐厅 食物 味道 饮食
烹饪 食材 菜谱 厨房 味道
做饭 厨房 食材 菜谱 饮食
cooking 菜谱 厨房 食材 味道
咖啡 饮品 烘焙 香气 咖啡因
拿铁 饮品 牛奶 香气 咖啡因
coffee 咖啡因 香气 烘焙 饮品
睡眠 休息 夜晚 疲劳 作息
睡觉 作息 夜晚 休息 疲劳
失眠 夜晚 疲劳 作息 压力
sleep 作息 休息 夜晚 疲劳
运动 健康 身体 训练 体力
锻炼 身体 训练 体力 健康
健身 训练 体力 身体 力量
跑步 训练 体力 耐力 健康
exercise 身体 体力 健康 训练
焦虑 压力 情绪 担忧 紧张
不安 情绪 担忧 紧张 感受
anxiety 担忧 压力 紧张 情绪
开心 感受 喜悦 情绪 笑容
快乐 笑容 喜悦 情绪 幸福
高兴 喜悦 感受 笑容 情绪
下雨 天气 雨伞 潮湿 降水
雨天 天气 降水 潮湿 雨伞
rain 潮湿 降水 天气 雨伞
海边 海浪 沙滩 风景 海岸
海滨 沙滩 风景 海浪 假期
beach 海浪 沙滩 风景 海岸
猫咪 宠物 胡须 毛发 喵
小猫 胡须 喵 宠物 毛发
cat 喵 宠物 毛发 胡须
小狗 宠物 毛发 汪 散步
犬类 汪 散步 毛发 宠物
dog 散步 汪 宠物 毛发
`.trim().split('\n').map(row => row.split(' '));

type Vector = Map<string, number>;
function increment(v: Vector, term: string, amount = 1) { v.set(term, (v.get(term) ?? 0) + amount); }
function normalize(v: Vector) {
  let length = 0;
  for (const weight of v.values()) length += weight * weight;
  if (length) for (const [key, weight] of v) v.set(key, weight / Math.sqrt(length));
  return v;
}

function train() {
  const counts = new Map<string, Vector>(), totals: Vector = new Map();
  let pairs = 0;
  for (const row of observations) for (const term of row) {
    const contexts = counts.get(term) ?? new Map<string, number>();
    for (const context of row) if (term !== context) {
      increment(contexts, context); increment(totals, term); pairs++;
    }
    counts.set(term, contexts);
  }
  for (const [term, contexts] of counts) {
    for (const [context, count] of contexts) {
      const pmi = Math.log(count * pairs / (totals.get(term)! * totals.get(context)!));
      contexts.set(context, Math.max(0, pmi));
    }
    normalize(contexts);
  }
  return counts;
}

const vectors = train();
const tokenizer = new RegExp('[a-z]+|' + [...vectors.keys()].filter(t => !/^[a-z]+$/.test(t)).sort((a,b) => b.length - a.length).join('|'), 'g');

export function embed(text: string) {
  const tokens = new Set(text.normalize('NFKC').toLowerCase().match(tokenizer));
  const vector: Vector = new Map();
  for (const token of tokens) for (const [term, weight] of vectors.get(token) ?? []) increment(vector, term, weight);
  return normalize(vector);
}

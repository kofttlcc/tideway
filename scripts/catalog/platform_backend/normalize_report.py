# -*- coding: utf-8 -*-
"""Local editorial conversion for the authored report only; no source edits."""
from common import EVIDENCE,read
path=EVIDENCE/'README.md'
text=path.read_text()
pairs='与與 证證 个個 于於 无無 并並 时時 标標 签簽 术術 图圖 实實 录錄 阶階 当當 点點 态態 为為 类類 声聲 称稱 终終 护護 发發 后後 过過 区區 认認 源源 观觀 产產 选選 设設 计計 载載 执執 值值 条條 件件 门門 对對 应應 路路 径徑 继繼 续續 迁遷 移移 体體 间間 开開 关關 别別 数數 据據 读讀 写寫 显顯 示示 错錯 误誤 失失 败敗 变變 更更 动動 编編 译譯 验驗 够夠 码碼 块塊 保保 留留 这這 那那 则則 式式 确確 定定 原原 准準 范範 围圍 扩擴 缩縮 备備 注注 限限 制制 户戶 务務 仅僅 额額 强強 分分 齐齊 待待 息息 权權 限限 两兩 杂雜 处處 寻尋 完完 整整 检檢 察察 测測 试試 还還 复復 报報 问問 题題 存存 储儲 内內 外外 贝貝 带帶 參參 旧舊 新新 隐隱 窗窗 层層 把把 类類 起起 拒拒 绝絕 涉涉 及及 临臨 刚剛 宁寧 样樣 双雙 常常 见見 幂冪 稳穩 通通 讯訊 传傳 材材 质質 视視 唯唯 础礎 从從 截截 止止 除除 核核 摘摘 许許 获獲 取取 收收 战戰 创創 建建 序序 跨跨 派派 预預 覆覆 拼拼 释釋 明明 阻阻 断斷 另另 拟擬 难難 总總 约約 授授 让讓 按按 专專 属屬 适適 合合 容容 换換 默默 否否 协協 议議 关關 闭閉 谓謂 随隨 迟遲 转轉 损損 报報 脚腳 联聯 统統 份份 寿壽 环環 境境 拨撥 证證 暂暫 戒戒 历歷 史史 删刪 隐隱 藏藏 模模 板板 持持 坚堅 气氣 温溫 查查 实實 败敗 优優 冒冒 充充 强強 承承 负負 启啟 类類 样樣 达達 気氣 帧幀 残殘 员員 拥擁 束束 干幹 拟擬 陈陳 忆憶 继繼 应應 台臺 触觸 晚晚 链鏈 秒秒 隙隙 扰擾 纷紛 构構 开開 刻刻 责責 温溫 酸酸 汉漢 解解 网網 能能 确確 秘秘 升昇 帮幫 维維 切切 单單 周週 组組 询詢 队隊 吞吞 线線 抽抽 冻凍 含含 参參 包包 语語 节節 效效 影影 响響 找找 指指 令令 结結 论論 怀懷 疑疑 候候 故故 静靜 程程 树樹 质質 整整 赋賦 束束 正正 接接 連連 接接 忽忽 码碼'
mapping={}
for pair in pairs.split():
 if len(pair)==2:mapping[ord(pair[0])]=pair[1]
for pair in '须須 来來 现現 会會 没沒 们們 该該 边邊 钥鑰 决決 异異 费費 订訂 独獨 义義 项項 采採 择擇 给給 资資 状狀 际際 扫掃 将將 盖蓋 览覽 诊診 领領 识識 愿願 装裝 离離 辑輯 罗羅 审審 阅閱 轮輪 叠疊 记記 针針 顺順 导導 诱誘 险險 较較 价價 致致 争爭 丢丟 义義 内內 译譯 云雲 进進 风風 机機 调調 络絡 盘盤 荐薦 说說 拦攔 场場 冲衝 满滿 绑綁 输輸 归歸 竞競 细細 依依 档檔'.split():mapping[ord(pair[0])]=pair[1]
text=text.translate(mapping).replace('批準','批准')
type_count=len(read(EVIDENCE/'payload-contracts.json')['payloads'])
for before,after in {
 'C01–C33':'C01–C35','25 組':f'{type_count} 組','28 組':f'{type_count} 組','35 組':f'{type_count} 組','38 組':f'{type_count} 組','F01–F21':'F01–F22','21個入口':'22個入口','21個callback':'22個callback','F01–F12、F21偏S4':'F01–F12、F21–F22偏S4',
 'future-verification 案例':'future-verification 案例',
 '只在另行授權的受控範圍做constructor/check':'依後續T0 S4分包沿用既有實作／本地驗證授權，在明確受控資源範圍做constructor/check',
}.items():text=text.replace(before,after)
needle='- **局部DNS索引路徑**'
insert='- **local options／stack與DNS取消**：OpenInterface收到local options副本，核心只同步Name，再把原持有options交給stack；不可假設custom adapter任意改值都傳到每個consumer。local DNS caller取消返回也不證明host goroutine已完成或排空。C34/C35/F22。\n'
assert needle in text
if '- **local options／stack與DNS取消**' not in text:text=text.replace(needle,insert+needle)
path.write_text(text)
print('report normalized and authorization/22-case wording synchronized')

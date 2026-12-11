+++
date = "2026-06-15T14:30:00+08:00"
draft = false
title = "使用 index"
description = ""
tags = ["index"]
categories = ["DB"]
+++

## 複合索引
- 在 WHERE 條件中寫入欄位的先後順序「完全不會」影響索引的命中，會依照『最左前綴原則』
✨ MySQL 在執行查詢前，會透過查詢優化器（Optimizer）將 SQL 語句重新排版與優化
✨ 隱含主鍵特性： 在 InnoDB 中，所有次級索引（Secondary Index）底層都會自動附帶主鍵欄位（即 order_id 與 created_at）

```text
# 次級索引（Secondary Index）底層真實的欄位順序
- PRIMARY
order_id,created_at
- 次級索引
brand_id,user_id
🔍 物理底層的真實 Key 排列結構：
brand_id ➔ user_id ➔ order_id ➔ created_at

❓ brand_id,user_id,created_at 需要存在嗎
取決於你的 created_at 是用來做「過濾/排序」還是「單純讀取」
❌ 情況一：不需要設定 [單純 SELECT created_at 或是當主鍵回表]
SELECT order_id, created_at 
FROM orders 
WHERE brand_id = 'G1' AND user_id = 'P100';
✅ 情況二：建議設定 [需要對 created_at 進行範圍查詢或排序]
SELECT * FROM orders 
WHERE brand_id = 'G1' AND user_id = 'P100' 
  AND created_at >= '2026-10-01'
ORDER BY created_at DESC;

👉 若只有 (brand_id, user_id)：
底層順序為 (brand_id, user_id, order_id, created_at)
👉 若建立 (brand_id, user_id, created_at)：
底層順序改為 (brand_id, user_id, created_at, order_id)

- PRIMARY
order_id,created_at
- 複合索引
order_id,brand_id,user_id -> ❌ 多餘設定
```

## 注意 field 型態 [user_id 為 varchar]

```text
👉 搜尋條件 user_id = "111" [符合 field 型態]
1	SIMPLE	MainWagers	p202610a	range	PRIMARY,PlayerID,RefID,IX_GameIDPlayerIDAddDate,IX_AddDate,IX_WagerIDGameIDPlayerID,IX_GameIDPlayerID	IX_GameIDPlayerIDAddDate	86	NULL	275	27.10	Using index condition; Using where; Backward index scan

type：range（範圍掃描）
索引長度 (key_len)：86（三欄全用：game_id + player_id + created_at）
預估掃描列數 (rows)：275 筆
過濾比例 (filtered)：27.10%
排序機制 (Extra)：Backward index scan（直接利用索引倒序讀取）


👉 搜尋條件 user_id = 111 [不符合 field 型態]
1	SIMPLE	MainWagers	p202610a	ref	PRIMARY,PlayerID,RefID,IX_GameIDPlayerIDAddDate,IX_AddDate,IX_WagerIDGameIDPlayerID,IX_GameIDPlayerID	IX_GameIDPlayerIDAddDate	4	const	8779974	0.40	Using index condition; Using where; Using filesort

type：ref（等值比對，極高效率）
索引長度 (key_len)：4（僅用到最左邊的 game_id）
預估掃描列數 (rows)：8,779,974 筆
過濾比例 (filtered)：0.40%
排序機制 (Extra)：Using filesort（記憶體/磁碟臨時表硬排序）
```





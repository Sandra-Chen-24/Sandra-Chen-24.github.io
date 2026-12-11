+++
date = "2026-06-15T14:30:00+08:00"
draft = false
title = "使用 partition"
description = ""
tags = ["partition"]
categories = ["DB"]
+++

## ❓ 完全複製一模一樣的整張大表（包含所有分區與資料）
💡 同座 DB
👉 用指令 [比用 LOAD DATA LOCAL INFILE 快 10 倍 ⚠️ 但記得切時間，不然資料量太大表會鎖死 (每次最多大概 60 萬筆就好)]
INSERT INTO ${table_name}_TestPartitions SELECT * FROM ${table_name} WHERE DATE(created_at) = "2026-03-26";
⭐ 比較表有沒有 index 寫入速度
-- with index / without index [6467685 筆資料]
--  88s / 47s  -> 833567
-- 183s / 55s  -> 1000931
-- 105s / 36s  -> 658672
-- 157s / 44s  -> 814925
-- 145s / 35s  -> 656903
-- 148s / 34s  -> 647266
-- 175s / 36s  -> 652681
-- 135s / 44s  -> 605833
-- 170s / 237s -> 596907
-- total 1276s / 568s + 2hr 7mins [add index]


💡 不同座 DB
👉 最快的方法是直接複製硬碟上的 .ibd 實體檔案 [還沒試過]

```text
## 在目的地建立一張結構相同的空表
CREATE TABLE aaa_clone LIKE aaa;

## 把新表的「衣服」脫掉（捨棄它的空檔案空間）
ALTER TABLE aaa_clone DISCARD TABLESPACE;

## 把舊表鎖定並刷入硬碟（提取實體檔案）
FLUSH TABLES aaa FOR EXPORT;

## 作業系統底層（OS）複製檔案
去 MySQL 的 data 目錄下，把 aaa#p#*.ibd（所有分區的實體檔案）直接 cp (複製) 一份，並改名為 aaa_clone#p#*.ibd

## 解除舊表鎖定
UNLOCK TABLES;

## 讓新表「穿上衣服」（載入剛剛複製過來的檔案）
ALTER TABLE aaa_clone IMPORT TABLESPACE;
```

👉 LOAD DATA LOCAL INFILE (檔案在工程師的本機)

```text
## 調整 TablePlus 連線設定
選擇 「Edit...」 (編輯連線) -> 「Other options」-> ENABLE LOAD DATA LOCAL INFILE

## 用 UI Import
⚠️ 超級慢

## 先把資料 Export 出來
### 切割成小檔案
```text
tail -n +2 slotWagers-0531.csv | split -l 300000 - "split_temp_" && for f in split_temp_*; do head -n 1 slotWagers-0531.csv | cat - "$f" > "slotWagers-0531-${f#split_temp_}.csv" && rm "$f"; done
```text

### 批量倒入資料表 [300000筆大概兩分鐘]
```text
LOAD DATA LOCAL INFILE '/path/to/your/file.csv'
INTO TABLE your_table_name
CHARACTER SET utf8mb4           -- 🎯 指定檔案編碼（防止中文亂碼）
FIELDS TERMINATED BY ','        -- 🎯 欄位與欄位之間的分隔符號（CSV 通常是逗號）
ENCLOSED BY '"'                 -- 🎯 欄位是否用雙引號包起來（選填）
LINES TERMINATED BY '\n'        -- 🎯 換行符號（Windows 常用 \r\n，Linux 常用 \n）
IGNORE 1 LINES                  -- 🎯 跳過第一行（通常第一行是標題欄位名）
(col1, col2, col3);             -- 🎯 對應資料表的實體欄位順序（選填）
```

🎯🎯🎯 直接管道串流匯入目標 DB (Pipe 寫法)
mysql -h <來源_DB_IP> -P 3306 -u <帳號> -p --quick --skip-column-names \
  -e "SELECT * FROM source_db.MainWagers WHERE id BETWEEN 1 AND 5000000" \
  | mysql -h <目標_DB_IP> -P 3306 -u <帳號> -p --local-infile target_db \
  -e "LOAD DATA LOCAL INFILE '/dev/stdin' INTO TABLE MainWagers FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n';"
💡 [表格已建立 partition 跟 index]
✅ 小量(1萬筆)批次寫入100萬筆:  1086 s [~ 18 mins]
💡 [表格已建立 partition 未建立 index]
✅ 1 萬筆：輸出+寫入 ~ 10 s [加上 order by 小量多次寫入 10 萬筆 ~ 2 mins]
✅ 10 萬筆：輸出+寫入 ~ 2 mins [加上 order by 變超久]
✅ 100 萬筆：輸出+寫入 ~ 33 mins [❗❗❗❗33mins 沒寫完中斷 0 筆...]
✅ 小量(1萬筆)批次寫入100萬筆: 1208 s [~ 20 mins] ⚠️ 加 index 190 s, RENAME TABLE 1 s
✨✨✨✨✨✨✨
-- 查看所有正在運行或卡住的交易（特別注意 trx_state 與 trx_rows_locked）
SELECT trx_id, trx_mysql_thread_id, trx_state, trx_started, trx_rows_locked, trx_query
FROM information_schema.INNODB_TRX;
-- 刪除卡住的連線
KILL ${trx_mysql_thread_id};
✨✨✨✨✨

👉 mysqldump
## 步驟 1：匯出並即時壓縮（在本地 Terminal 執行）
mysqldump -h <來源_DB_IP> -P 3306 -u <帳號> -p \
  --set-gtid-purged=OFF \
  --skip-add-drop-table \ ❗ 否則有同名表會直接刪除，因為有[DROP TABLE IF EXISTS]
  --no-create-info \ ❗ 不要有[CREATE TABLE]
  --single-transaction \
  --quick \
  --default-character-set=utf8mb4 \
  <資料庫名稱> MainWagers | gzip > ~/Desktop/MainWagers.sql.gz
✅ 執行 ls -lh ~/Desktop/MainWagers.sql.gz，應看到非 0 的檔案大小

❓ 如果想導出 100 萬筆作為測試且更改表名稱
time (mysqldump -h <來源_DB_IP> -P 3306 -u <帳號> -p \
  --set-gtid-purged=OFF \
  --skip-add-drop-table \
  --single-transaction \
  --quick \
  --where="1=1 LIMIT 1000000" \
  <來源_DB> MainWagers_TestPartitions \
  | sed 's/MainWagers_TestPartitions/MainWagers_NewName/g' \
  | gzip > ~/Desktop/MainWagers_1M_sample.sql.gz)

🚀 先檢查內容：zgrep -i "DROP TABLE" ~/Desktop/MainWagers_2_sample.sql.gz
🚀 管道分頁瀏覽（可上下滾動、按 / 關鍵字搜尋）：zless ~/Desktop/MainWagers_2_sample.sql.gz
[Space / PageDown：下一頁, b / PageUp：上一頁, /MainWagers + Enter：搜尋 MainWagers 關鍵字, q：離開預覽]
✅ 1 萬筆：輸出 1-2 mins [576K], 寫入 1-2 mins
✅ 10 萬筆：輸出 1-2 mins [6.1M], 寫入 ~ 13 mins
✅ 100 萬筆：輸出 ~ 9 mins [55M]

## 步驟 2：在目標 DB 建立對應的 Database（若尚未建立）
mysql -h <目標_DB_IP> -u <帳號> -p -e "CREATE DATABASE IF NOT EXISTS <目標_資料庫名稱>;"

## 步驟 3：解壓縮並串流匯入目標 DB
gunzip < ~/Desktop/MainWagers.sql.gz | mysql -h <目標_DB_IP> -u <帳號> -p <目標_資料庫名稱>

🎯🎯🎯 直接管道串流匯入目標 DB (Pipe 寫法)[先建立 ~/.my.cnf 設定檔]
mysqldump -h <來源_DB_IP> \
  --set-gtid-purged=OFF \
  --skip-add-drop-table \
  --single-transaction \
  --quick \
  --where="1=1 LIMIT 100000" \
  <來源_DB_名稱> MainWagers \
  | sed 's/`MainWagers`/`MainWagers_TestBulkImport`/g' \
| mysql -h <目標_DB_IP> <目標_DB_名稱>
💡 [表格已建立 partition 跟 index]
✅ 1 萬筆：輸出+寫入 ~ 1 min
✅ 10 萬筆：輸出+寫入 ~ 7 mins
✅ 100 萬筆：輸出+寫入 ~ 42 mins 還沒好 [只有寫 639077 筆]💀💀💀
💡 [表格已建立 partition 未建立 index]
✅ 1 萬筆：輸出+寫入 ~ 2 min
✅ 10 萬筆：輸出+寫入 ~ 7 mins, 加 index ~ 15 s
⭐ 這個方式表有沒有 index 寫入速度差別不大

‼️‼️‼️‼️ 移除非 PRIMARY 的 index ‼️‼️‼️‼️ 
SELECT 
    CONCAT('ALTER TABLE `', TABLE_SCHEMA, '`.`', TABLE_NAME, '` DROP INDEX `', INDEX_NAME, '`;') AS drop_index_script
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = '你的資料庫名稱'
  AND TABLE_NAME = 'TestBulkImport'
  AND INDEX_NAME != 'PRIMARY'
GROUP BY TABLE_SCHEMA, TABLE_NAME, INDEX_NAME;

‼️‼️‼️‼️ 加 index ‼️‼️‼️‼️ 
ALTER TABLE `sss`.`TestBulkImport`
  ADD INDEX `idx_game_player` (`game_id`, `player_id`),
  ADD INDEX `idx_created_at` (`created_at`);

‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️
mysqldump: [Warning] Using a password on the command line interface can be insecure.
mysql: [Warning] Using a password on the command line interface can be insecure.
💡 為什麼會出現這個警告？
MySQL Client 會有這個保護機制，是因為當你在 Command Line 直接寫入 -pMyPassword 時：
👉 指令會被記錄在 Shell 歷史中（例如 ~/.zsh_history），任何能接觸你電腦的人都能查到密碼
👉 其他使用者可透過 ps aux 查看到：在作業系統的行程列表（Process List）中，密碼會以明文呈現

🛠️ 如何消除警告並提高安全性
步驟 1：建立 ~/.my.cnf 設定檔
cat << 'EOF' > ~/.my.cnf
[client]
user = aaa
password = 你的實際密碼
EOF

步驟 2：設定安全存取權限（關鍵）
chmod 600 ~/.my.cnf

步驟 3：簡化後的執行指令
mysqldump -h <目標_DB_IP> -P 3306 \
  --set-gtid-purged=OFF \
  --skip-add-drop-table \
  --single-transaction \
  --quick \
  --where="1=1 LIMIT 100000" \
  <來源_DB_名稱> MainWagers \
  | sed 's/`TestPartitions`/`TestBulkImport`/g' \
  | mysql -h <目標_DB_IP> -P 3306 <目標_DB_名稱>
‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️‼️

```text
# 1. 在來源庫（或透過 Client）導出 CSV 檔 (可按 ID 分區間導出)
mysql -h source_host -u user -p -e "SELECT * FROM source_db.MainWagers WHERE id BETWEEN 1 AND 5000000" > /tmp/wagers_1.csv
mysql -h source_host -u user -p -e "SELECT * FROM source_db.MainWagers WHERE id BETWEEN 5000001 AND 10000000" > /tmp/wagers_2.csv

# 2. 在目標庫載入 CSV（速度遠比 INSERT 快 10 倍以上）
mysql -h target_host -u user -p target_db -e "LOAD DATA LOCAL INFILE '/tmp/wagers_1.csv' INTO TABLE MainWagers;"
mysql -h target_host -u user -p target_db -e "LOAD DATA LOCAL INFILE '/tmp/wagers_2.csv' INTO TABLE MainWagers;"
```

## 資料表大小
✨ 查詢單一資料表總大小
SELECT 
    table_name AS `Table`,
    ROUND(table_rows / 1000000, 2) AS `Estimated_Rows_Millions`,
    ROUND(data_length / 1024 / 1024 / 1024, 2) AS `Data_Size_GB`,
    ROUND(index_length / 1024 / 1024 / 1024, 2) AS `Index_Size_GB`,
    ROUND((data_length + index_length) / 1024 / 1024 / 1024, 2) AS `Total_Size_GB`,
    ROUND(data_free / 1024 / 1024 / 1024, 2) AS `Unused_Space_Fragmentation_GB`
FROM information_schema.TABLES
WHERE table_schema = '你的資料庫名稱' 
  AND table_name = 'MainWagers';

✨ 若資料表已啟用 Partition（按分區查看大小
SELECT 
    partition_name AS Partition_Name,
    table_rows AS Estimated_Rows,
    ROUND(data_length / 1024 / 1024, 2) AS `Data_MB`,
    ROUND(index_length / 1024 / 1024, 2) AS `Index_MB`,
    ROUND((data_length + index_length) / 1024 / 1024, 2) AS `Total_MB`
FROM information_schema.PARTITIONS
WHERE table_schema = '你的資料庫名稱' 
  AND table_name = 'MainWagers'
ORDER BY partition_name DESC;

## Partition
❓切完可以還原嗎
👉 可以，而且完全不會掉資料，但需要時間與硬碟空間，因為這涉及實體檔案的合併與重寫。如果表資料量極大（例如幾百 GB），這個指令會跑非常久，且在跑的期間會鎖表（Lock Table），並吃掉雙倍的硬碟空間。強烈建議在離峰時間（例如凌晨）執行

```text
ALTER TABLE aaa REMOVE PARTITIONING;
```

```text
## 檢查 partition 清單
SELECT
    PARTITION_NAME,
    PARTITION_DESCRIPTION,
    TABLE_ROWS
FROM information_schema.PARTITIONS
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = '${table_name}'
ORDER BY PARTITION_ORDINAL_POSITION;
⚠️ TABLE_ROWS 數量很不準確

✨✨✨ ## 檢查各 PARTITION 資料數量
SELECT COUNT(*) AS pmax_rows
FROM ${table_name} PARTITION (pmax);
👉 如果 pmax_rows > 0，先補缺少的 partition，再確認資料已移出 pmax

## 初始 partition
✨✨✨ 分區表在建立時，必須將分區欄位（通常是時間欄位）納入 PRIMARY KEY 之中
CREATE TABLE IF NOT EXISTS `${table_name}` (
    `wager_id` varchar (40) NOT NULL DEFAULT '0' COMMENT '唯一, 單向遞增, 由外部產生',
    `player_id` varchar(25) NOT NULL DEFAULT '0' COMMENT '用戶編號',
    `game_id` int(11) NOT NULL DEFAULT '0' COMMENT '遊戲ID',
    `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`wager_id`,`created_at`),
    KEY `PlayerID` (`player_id`),
    KEY `IX_AddDate` (`created_at`),
    KEY `IX_WagerIDGameIDPlayerID` (`wager_id`,`game_id`,`player_id`),
    KEY `IX_GameIDPlayerID` (`game_id`,`player_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8 COMMENT='遊戲主單'
PARTITION BY RANGE COLUMNS (`created_at`) (
    PARTITION p202605a VALUES LESS THAN ('2026-05-16 00:00:00'),
    PARTITION p202605b VALUES LESS THAN ('2026-06-01 00:00:00'),
    PARTITION p202606a VALUES LESS THAN ('2026-06-16 00:00:00'),
    PARTITION p202606b VALUES LESS THAN ('2026-07-01 00:00:00'),
    PARTITION p202607a VALUES LESS THAN ('2026-07-16 00:00:00'),
    PARTITION p202607b VALUES LESS THAN ('2026-08-01 00:00:00'),
    PARTITION p202608a VALUES LESS THAN ('2026-08-16 00:00:00'),
    PARTITION p202608b VALUES LESS THAN ('2026-09-01 00:00:00'),
    PARTITION pmax VALUES LESS THAN (MAXVALUE)
);

## 現存表新增 partition
⚠️ 這會重建表，正式環境要安排維護時段
ALTER TABLE ${table_name}
PARTITION BY RANGE COLUMNS (`created_at`) (
    PARTITION p202605a VALUES LESS THAN ('2026-05-16 00:00:00'),
    PARTITION p202605b VALUES LESS THAN ('2026-06-01 00:00:00'),
    PARTITION p202606a VALUES LESS THAN ('2026-06-16 00:00:00'),
    PARTITION p202606b VALUES LESS THAN ('2026-07-01 00:00:00'),
    PARTITION p202607a VALUES LESS THAN ('2026-07-16 00:00:00'),
    PARTITION p202607b VALUES LESS THAN ('2026-08-01 00:00:00'),
    PARTITION p202608a VALUES LESS THAN ('2026-08-16 00:00:00'),
    PARTITION p202608b VALUES LESS THAN ('2026-09-01 00:00:00'),
    PARTITION pmax VALUES LESS THAN (MAXVALUE)
);

## 從 pmax 拆出下一段半月 partition e.g. 新增 2026 年 9 月上半月
ALTER TABLE ${table_name}
REORGANIZE PARTITION pmax INTO (
    PARTITION p202609b VALUES LESS THAN ('2026-09-16 00:00:00'),
    PARTITION pmax VALUES LESS THAN (MAXVALUE)
);

❗ p202607a 放錯區，應該要放到 p202606b
ALTER TABLE ${table_name}
REORGANIZE PARTITION p202607a INTO (
    PARTITION p202606b VALUES LESS THAN ('2026-07-01 00:00:00'),
    PARTITION p202607a VALUES LESS THAN ('2026-07-16 00:00:00')
);

❗ p202607a 放錯區，應該要放到 p202606b
ALTER TABLE ${table_name}
REORGANIZE PARTITION p202603b, p202604a, p202604b, p202605a INTO (
    -- 🎯 將這四個舊分區打包成一個大分區，名字沿用 p202605a
    -- ⚠️ 邊界時間必須設定為原本 p202605a 的時間點（例如 2026-05-16）
    PARTITION p202605a VALUES LESS THAN ('2026-05-16 00:00:00')
);

## 刪除過期 partition
ALTER TABLE ${table_name} DROP PARTITION p202605a;
⚠️ DROP PARTITION 會刪除該 partition 內所有資料
```

## ⚠️ 玩 Partition 絕對不能踩的「三大血淚大坑」

```text
## 分區欄位一定要加入所有唯一索引（Unique / Primary Key）
e.g. UNIQUE KEY (user_id) -> UNIQUE KEY (user_id, created_at)，否則建表會直接被拒絕

## 查詢（SELECT）語法一定要帶上時間條件（Partition Pruning）
👉 否則 MySQL 找不到時間線索，會強行把 30 個 Partition 檔案全部打開掃描一遍（Partition Scan），反而比沒切之前還要慢

## 注意 MAXVALUE 的卡死風險
👉 Event 因為伺服器重啟或卡住沒執行，新資料會全部塞進 p_max 這個分區裡。久而久之 p_max 就會變成一個巨大的髒分區，未來你要再切分（Reorganize）會引發長時間的鎖表
✨✨✨ 黃金維運守則：自動化腳本最好提早建好未來的分區，保留容錯 buffer，並設定監控告警
```

## 自動化：利用 MySQL 內建的 EVENT 搭配 STORED PROCEDURE

```text
## 確保 MySQL 的 Event 功能有啟動
SHOW VARIABLES LIKE 'event_scheduler';

## 撰寫自動建立與刪除的 Stored Procedure
DELIMITER $$

CREATE PROCEDURE sp_rolling_check_half_month_partitions()
BEGIN
    DECLARE v_months_ahead INT DEFAULT 0;
    DECLARE v_check_date DATE;
    DECLARE v_year_month VARCHAR(6);
    
    DECLARE v_p_name_a VARCHAR(20);
    DECLARE v_p_name_b VARCHAR(20);
    DECLARE v_border_a VARCHAR(30);
    DECLARE v_border_b VARCHAR(30);
    DECLARE v_sql VARCHAR(1000);

    -- 迴圈檢查：從當月(0)開始，一路檢查到未來第 3 個月(3)，總共掃描 4 個年份月份
    WHILE v_months_ahead <= 3 DO
        -- 1. 計算目標月份的基準日期
        SET v_check_date = DATE_ADD(CURDATE(), INTERVAL v_months_ahead MONTH);
        SET v_year_month = DATE_FORMAT(v_check_date, '%Y%m');
        
        -- 2. 定義該月份 a 和 b 的分區名稱
        SET v_p_name_a = CONCAT('p', v_year_month, 'a');
        SET v_p_name_b = CONCAT('p', v_year_month, 'b');
        
        -- 3. 定義該月份 a 和 b 的 VALUES LESS THAN 邊界時間
        SET v_border_a = DATE_FORMAT(CONCAT(DATE_FORMAT(v_check_date, '%Y-%m-'), '16 00:00:00'), '%Y-%m-%d %H:%i:%s');
        SET v_border_b = DATE_FORMAT(DATE_ADD(LAST_DAY(v_check_date), INTERVAL 1 DAY), '%Y-%m-%d 00:00:00');

        -- 【檢查 A 分區】：例如 p202604a
        IF NOT EXISTS (
            SELECT 1 FROM information_schema.partitions 
            WHERE table_name = 'MainWagers_TestPartitions' -- 請替換成你的實體資料表名稱
              AND partition_name = v_p_name_a
        ) THEN
            -- 發現破洞，立刻從 pmax 重新切分出來
            SET v_sql = CONCAT(
                'ALTER TABLE MainWagers_TestPartitions REORGANIZE PARTITION pmax INTO (',
                'PARTITION ', v_p_name_a, ' VALUES LESS THAN (\'', v_border_a, '\'), ',
                'PARTITION pmax VALUES LESS THAN (MAXVALUE))'
            );
            -- 標準換行執行，防範語法解析錯誤
            SET @v_execute_sql = v_sql; 
            PREPARE stmt FROM @v_execute_sql; 
            EXECUTE stmt; 
            DEALLOCATE PREPARE stmt;
        END IF;

        -- 【檢查 B 分區】：例如 p202604b
        IF NOT EXISTS (
            SELECT 1 FROM information_schema.partitions 
            WHERE table_name = 'MainWagers_TestPartitions' -- 請替換成你的實體資料表名稱
              AND partition_name = v_p_name_b
        ) THEN
            -- 發現破洞，立刻從 pmax 重新切分出來
            SET v_sql = CONCAT(
                'ALTER TABLE MainWagers_TestPartitions REORGANIZE PARTITION pmax INTO (',
                'PARTITION ', v_p_name_b, ' VALUES LESS THAN (\'', v_border_b, '\'), ',
                'PARTITION pmax VALUES LESS THAN (MAXVALUE))'
            );
            -- 標準換行執行，防範語法解析錯誤
            SET @v_execute_sql = v_sql; 
            PREPARE stmt FROM @v_execute_sql;
            EXECUTE stmt; 
            DEALLOCATE PREPARE stmt;
        END IF;

        -- 進入下一個月份的檢查
        SET v_months_ahead = v_months_ahead + 1;
    END WHILE;
    
END$$

DELIMITER ;
---
DELIMITER $$

CREATE EVENT ev_half_month_rolling_inspector
ON SCHEDULE EVERY 1 DAY
STARTS DATE_FORMAT(NOW(), '%Y-%m-%d 04:00:00') -- 每天凌晨 04:00 [因為 DB 時間要 -8 小時，所以會在中午執行]
DO
BEGIN
    -- 當 1 號 或 16 號時，才呼叫 Procedure
    IF DAY(CURDATE()) = 1 OR DAY(CURDATE()) = 16 THEN
        CALL sp_rolling_check_half_month_partitions();
    END IF;
END$$

DELIMITER ;
---

## 列出所有 SP 跟 EVENT
SHOW PROCEDURE STATUS WHERE Db = DATABASE();

SHOW EVENTS;
SELECT 
    EVENT_NAME AS '事件名稱',
    STATUS AS '目前狀態', -- ENABLED 代表有在跑，DISABLED 代表停用
    INTERVAL_VALUE AS '執行間隔',
    INTERVAL_FIELD AS '單位',
    LAST_EXECUTED AS '上一次執行時間'
FROM information_schema.EVENTS 
WHERE EVENT_SCHEMA = DATABASE();

DROP EVENT IF EXISTS event_name;


## 大表建立 partition 建議流程 & 注意事項

```text
# 風險控制
1. 磁碟空間必須足夠:
MySQL 在執行大表結構變更或資料轉移時，會同時存在「舊表」與「新表」
👉 確保 Cloud SQL 磁碟剩餘空間至少有該表大小的 2 到 2.5 倍

2. 避免使用 ALTER TABLE ... PARTITION BY 直接轉化
原因： 這會產生 Exclusive Metadata Lock，導致該表所有讀寫請求卡死（Lock Wait Timeout），且在中途失敗時 Rolling back 會耗費極長時間
推薦作法： 採用影子表切換法 (Shadow Table Method)
✨✨✨ 影子表切換法 (Shadow Table Method) ✨✨✨
[舊表 MainWagers] --------------> 寫入同步 (雙寫/Triggers)
                                     │
                                     ▼
[新表 MainWagers_new (已 Partition)] ◄--- 歷史資料批次追補 (Batch Migration)

🎯 Step 1: 建立新的 Partition 影子表 (MainWagers_new)
🎯 Step 2: 離線演練 — 歷史數據批次倒資料 (Chunk Batching)
千萬不要用一次性 INSERT INTO ... SELECT，這會卡死 Buffer Pool 並鎖死舊表。請寫腳本按時間或 ID 區間分批倒入（如每次 5 萬筆）:
✨✨✨✨✨
INSERT INTO MainWagers_new 
SELECT * FROM MainWagers 
WHERE id BETWEEN 1 AND 50000;
# sleep 0.1s 避免 Buffer Pool 鎖定與 IOPS 衝高
✨✨✨✨✨
🎯 Step 3: 在測試環境進行正式演練
👉 壓測歷史搬移時間： 記錄 6,000 萬筆資料分批搬移共需要幾小時（估算 I/O 與 CPU 消耗）
👉 測試切換時間與短暫鎖定（Atomic RENAME）
❗這個操作是原子性的（Atomic），毫秒級完成，應用程式幾乎無感
✨✨✨✨✨
RENAME TABLE MainWagers TO MainWagers_old, MainWagers_new TO MainWagers;
✨✨✨✨✨
👉 切換完成後，將 MainWagers_old 剩餘的最新幾秒/幾分鐘資料補進新表


3. 主鍵與索引限制 (Primary Key & Unique Key)
硬性限制： MySQL 規定，Partition Key（例如 created_at）必須包含在表上的所有 Primary Key 和 Unique Key 中。
👉 如果目前的 Primary Key 只是 id 或 wager_id，必須先改為複合主鍵 (id, created_at)，否則建 Partition 會直接報錯 (ERROR 1503)
```

## 未建立 partition 刪除大量資料注意事項
❗ DELETE FROM MainWagers WHERE created_at <= '2026-08-01 00:00:00' 刪除 2,700 萬筆資料 是絕對禁止的危險操作
👉 長鎖表與 Lock Wait Timeout：持續鎖定大量的索引頁面，導致線上的遊戲寫入與查詢全部被卡死
👉 Buffer Pool 被污染與 Disk IOPS 爆表：載入巨量 Undo/Redo Log 頁面，把快取中的熱資料全洗掉
👉 刪除後不會釋放硬碟空間：InnoDB 刪除資料後只會在 Data Page 留下標記（Fragmentation），實體磁碟容量不會還給 GCP，表格產生了巨大的碎片（Space Fragmentation）
❗ 千萬不要在離峰時間隨意執行 OPTIMIZE TABLE MainWagers;（這會觸發全表 Copy 重建並強行鎖表數小時），建議配合「影子表（Shadow Table）建 Partition」 流程，建立新分區表並將剩餘資料移過去後，直接 DROP TABLE MainWagers_old，實體磁碟容量就會一次性全部釋放回來

✨ 使用 Chunking Batch Delete（主鍵切區分批刪除），配合 sleep 讓資料庫有喘息的時間

``` text
DELIMITER //

CREATE PROCEDURE BatchDeleteOldWagers()
BEGIN
    DECLARE rows_affected INT DEFAULT 1;
    
    -- 每次刪除 5,000 筆，直到找不到符合條件的資料
    WHILE rows_affected > 0 DO
        DELETE FROM MainWagers 
        WHERE created_at <= '2026-08-01 00:00:00' 
        LIMIT 5000;
        
        SET rows_affected = ROW_COUNT();
        
        -- 關鍵：暫停 0.2 秒，讓 Master 把 binlog 寫入並讓 Slave 消化同步
        DO SLEEP(0.2);
    END WHILE;
END //

DELIMITER ;

-- 執行刪除程序
CALL BatchDeleteOldWagers();

-- 完成後刪除預存程序
DROP PROCEDURE IF EXISTS BatchDeleteOldWagers;
```

🎯 為什麼 LIMIT 5000
5,000 筆是一個平衡點（鎖定時間短、Undo Log 生成少、Slave 同步順暢）。如果 created_at 上有索引，5,000 筆的刪除耗時會在幾毫秒到數十毫秒內完成
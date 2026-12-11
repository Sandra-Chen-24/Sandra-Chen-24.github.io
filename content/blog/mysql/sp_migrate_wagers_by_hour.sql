DELIMITER $$

DROP PROCEDURE IF EXISTS sp_migrate_wagers_by_hour$$

CREATE PROCEDURE sp_migrate_wagers_by_hour(
    IN p_start_date DATETIME,  -- 起始時間（不包含此秒，例如 '2026-05-01 00:00:00'）
    IN p_end_date DATETIME     -- 結束時間（包含此秒，例如 '2026-05-31 00:00:00'）
)
BEGIN
    DECLARE v_curr_start DATETIME;
    DECLARE v_curr_end DATETIME;

    SET v_curr_start = p_start_date;

    WHILE v_curr_start < p_end_date DO
        -- 每次推進 1 天（若單日資料量仍超過 50 萬筆，可改成 INTERVAL 6 HOUR 或 1 HOUR）
        SET v_curr_end = DATE_ADD(v_curr_start, INTERVAL 8 HOUR);
        
        IF v_curr_end > p_end_date THEN
            SET v_curr_end = p_end_date;
        END IF;

        -- 執行單日搬移（使用 INSERT IGNORE 避免重複執行時主鍵衝突報錯）
        INSERT IGNORE INTO Table_TestBulkImport2
        SELECT *
        FROM Table_TestPartitions
        WHERE created_at > v_curr_start
          AND created_at <= v_curr_end;

        -- 每跑完一天就自動提交（Auto-commit），釋放鎖與 Undo Log 空間
        DO SLEEP(0.1); -- 短暫停頓 0.1 秒，降低對線上 I/O 與主從同步（Replication Lag）的衝擊

        -- 推進游標到下一天
        SET v_curr_start = v_curr_end;
    END WHILE;
END$$

DELIMITER ;
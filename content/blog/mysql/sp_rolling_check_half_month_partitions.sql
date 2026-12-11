DELIMITER $$

CREATE PROCEDURE `sp_rolling_check_half_month_partitions`()$$
BEGIN
    DECLARE v_months_ahead INT DEFAULT 0;
    DECLARE v_check_date DATE;
    DECLARE v_year_month VARCHAR(6);
    
    DECLARE v_p_name_a VARCHAR(20);
    DECLARE v_p_name_b VARCHAR(20);
    DECLARE v_border_a VARCHAR(30);
    DECLARE v_border_b VARCHAR(30);
    DECLARE v_sql VARCHAR(1000);

    -- 迴圈檢查：從當月(0)開始，一路檢查到未來第 2 個月(2)，總共掃描 3 個年份月份
    WHILE v_months_ahead <= 2 DO
        -- 1. 計算目標月份的基準日期
        SET v_check_date = DATE_ADD(CURDATE(), INTERVAL v_months_ahead MONTH);
--         SET v_check_date = DATE_ADD('2026-03-18', INTERVAL v_months_ahead MONTH);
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
            WHERE table_name = 'TestTable'
              AND partition_name = v_p_name_a
        ) THEN
            -- 發現破洞，立刻從 pmax 重新切分出來
            SET v_sql = CONCAT(
                'ALTER TABLE TestTable REORGANIZE PARTITION pmax INTO (',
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
            WHERE table_name = 'TestTable'
              AND partition_name = v_p_name_b
        ) THEN
            -- 發現破洞，立刻從 pmax 重新切分出來
            SET v_sql = CONCAT(
                'ALTER TABLE TestTable REORGANIZE PARTITION pmax INTO (',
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
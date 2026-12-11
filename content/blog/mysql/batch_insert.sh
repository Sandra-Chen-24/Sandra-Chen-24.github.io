#!/usr/bin/env bash
set -euo pipefail

DB_HOST="127.0.0.1"
DB_NAME="testDB"
SRC_TABLE="Table_TestPartitions"
DST_TABLE="Table_TestBulkImport2"

LIMIT=10000
TARGET_ROWS=1000000
LAST_ID=""
PROCESSED=0

while (( PROCESSED < TARGET_ROWS )); do
    # 1. 使用單引號包覆字串游標，強制走 Primary Key 索引（毫秒級完成）
    NEXT_ID=$(mysql -h "$DB_HOST" --skip-column-names -e "
        SELECT MAX(wager_id) FROM (
            SELECT wager_id FROM ${DB_NAME}.${SRC_TABLE}
            WHERE wager_id > '${LAST_ID}'
            ORDER BY wager_id ASC
            LIMIT ${LIMIT}
        ) t;
    ")

    if [[ -z "$NEXT_ID" || "$NEXT_ID" == "NULL" ]]; then
        break
    fi

    echo "[$(date '+%F %T')] 正在遷移 wager_id 區間: ('${LAST_ID}' ~ '${NEXT_ID}'] ..."

    # 2. 加上單引號範圍查詢與 timeout/packet 保護，避免連線中斷
    mysql -h "$DB_HOST" --quick --skip-column-names --max_allowed_packet=512M \
      -e "SET SESSION net_write_timeout=600; SELECT * FROM ${DB_NAME}.${SRC_TABLE} WHERE wager_id > '${LAST_ID}' AND wager_id <= '${NEXT_ID}' ORDER BY wager_id ASC;" \
    | mysql -h "$DB_HOST" --local-infile --max_allowed_packet=512M "$DB_NAME" \
      -e "SET SESSION net_read_timeout=600, wait_timeout=28800; LOAD DATA LOCAL INFILE '/dev/stdin' INTO TABLE ${DST_TABLE} FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n';"

    LAST_ID="$NEXT_ID"
    PROCESSED=$(( PROCESSED + LIMIT ))
done

echo "[$(date '+%F %T')] 遷移完成！"
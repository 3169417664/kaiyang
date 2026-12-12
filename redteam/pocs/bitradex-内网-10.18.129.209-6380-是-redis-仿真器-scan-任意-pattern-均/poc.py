payload（一行一条，race4.py 用 line.split(" ") 分段，Lua 参数内不能含空格）：
PING
AUTH JELbs4JSUkTPFhtKkXek
TYPE __px_not_exist__
GET __px_not_exist__
EXISTS __px_not_exist__
EVAL return\t1 0
SCAN 0 MATCH __px_none__* COUNT 10
DBSIZE
INFO server

判读：
- TYPE→+string / GET→"\r\n" / EVAL→+OK / SCAN 假 pattern 出 3 个键 = 仿真器，立即停手。
- 真 Redis: TYPE→+none, GET→$-1, EVAL return 1 0→:1, SCAN 假 pattern→*2 $1 0 *0。
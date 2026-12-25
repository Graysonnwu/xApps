#!/bin/zsh
# 会真的把内建屏背光关掉几次，每次约 1 秒。运行前先停用装好的 xAwake：“合盖不睡眠”是全系统共用的一位。
T=${0:A:h}; S=$(mktemp -d); mkdir $S/run
clang -Os -DTESTHOOK -DGRACE=2 -DPATROL=3 -Wno-unknown-attributes $T/../Sources/{main,agent}.c -framework IOKit -framework CoreGraphics -framework CoreFoundation -o $S/agent-test
clang $T/bright.c -framework CoreGraphics -o $S/bright; clang $T/set1.c -framework IOKit -o $S/set1
cd $S/run
ok(){ if [[ "$2" == "$3" ]]; then echo "PASS $1"; else echo "FAIL $1：得到 [$2] 期望 [$3]"; fi }
flags(){ notifyutil -g app.xawake.test.status | awk '{print $2 % 256}'; }
poke(){ notifyutil -p app.xawake.test.poke; sleep ${1:-0.3}; }
holds(){ pmset -g assertions | grep -c "pid $P(agent-test)"; }
defaults delete app.xawake.test 2>/dev/null
set_(){ defaults write app.xawake.test "$@"; notifyutil -p app.xawake.test.reload; sleep 0.3; }
why(){ notifyutil -g app.xawake.test.status | awk '{print int($2 / 256) % 256}'; }
b0=$($S/bright); T0=$(date "+%Y-%m-%d %H:%M:%S")
$S/agent-test --agent & P=$!; sleep 0.6
ok "用电池启动：不干预" "$(flags)/$(holds)" "1/0"
touch ac; poke; ok "插电：开始保持在线" "$(flags)/$(holds)" "71/2"
touch lid; poke 0.5; b1=$($S/bright); f1=$(flags); lk=$(ioreg -n Root -d1 -a | grep -c CGSSessionScreenIsLocked)
rm lid; poke 0.8; b2=$($S/bright)
ok "合盖：只关背光" "$f1/$b1" "111/0.00"
ok "合盖时没有锁屏" "$lk" "0"
ok "开盖：亮度恢复" "$b2" "$b0"
ok "开盖记录：未睡眠未锁屏" "$(defaults read app.xawake.test lastClosed | grep -c 'locked = 0')" "1"
rm ac; poke; ok "刚拔电：宽限期内仍在线" "$(flags)/$(holds)" "69/2"
touch ac; poke 2.5; ok "宽限期内插回：不中断" "$(flags)/$(holds)" "71/2"
rm ac; poke 2.6; ok "拔电超时：恢复默认" "$(flags)/$(holds)" "1/0"
touch ac lid; poke 0.5; ok "合盖中插电" "$(flags)/$($S/bright)" "111/0.00"
kill -9 $P; wait $P 2>/dev/null; rm lid
$S/agent-test --agent & P=$!; sleep 1; ok "强杀后重启：亮度恢复" "$($S/bright)" "$b0"
touch lid; poke 0.4; rm ac; poke 2.6; ok "电池合盖到期：放开睡眠且不点亮屏幕" "$(flags)/$($S/bright)" "41/0.00"
rm lid; poke 0.8; ok "之后开盖：亮度恢复" "$($S/bright)" "$b0"
touch ac lid; poke 0.4; kill -9 $P; wait $P 2>/dev/null; rm lid; $S/agent-test --cleanup
ok "被强杀后停用：亮度和状态复原" "$($S/bright)/$(flags)" "$b0/0"
$S/agent-test --agent & P=$!; sleep 0.8
footprint $P | grep -E "Footprint"
# ---- 自定义设置。grace 设 0，条件一变立即见效
rm -f lid ac; echo 60 > percent; poke 2.4; set_ grace -int 0
ok "默认：用电池不保持" "$(flags)/$(holds)/$(why)" "1/0/2"
set_ battery -bool true; ok "允许用电池：保持" "$(flags)/$(holds)/$(why)" "69/2/0"
echo 20 > percent; poke; ok "电量到下限：停" "$(flags)/$(why)" "1/3"
touch ac; poke; ok "低电量但插着电：保持" "$(flags)/$(why)" "71/0"
set_ lid -bool false; ok "合盖照常睡：不再拦合盖" "$(flags)/$(holds)" "7/2"
set_ lid -bool true; set_ screen -bool false; ok "允许关屏：只留一项声明" "$(flags)/$(holds)" "71/1"; set_ screen -bool true
set_ schedule -bool true; set_ from -int 1320; set_ to -int 420
echo 1400 > clock; poke; a=$(why); echo 100 > clock; poke; b=$(why); echo 720 > clock; poke; ok "跨午夜时段：夜里在、白天不在" "$a/$b/$(why)" "0/0/4"
set_ from -int 480; set_ to -int 1380; ok "白天时段" "$(why)" "0"; set_ schedule -bool false
cp /bin/sleep ./probe; codesign -f -s - ./probe 2>/dev/null; set_ apps -array "$PWD/probe"; a=$(why); ./probe 30 & Q=$!; poke 0.4; b=$(why); kill $Q; wait $Q 2>/dev/null; poke; ok "只在指定程序运行时" "$a/$b/$(why)" "5/0/5"
set_ apps -array; set_ pausedUntil -date "$(date -u -v+3S '+%Y-%m-%d %H:%M:%S +0000')"; a=$(why)/$(holds); sleep 6.2; ok "暂停立即放开，到时自动恢复" "$a → $(why)/$(holds)" "1/0 → 0/2"
touch video; echo 61 > idle; set_ dimAfter -int 1; poke 1.4; a=$($S/bright); rm video; poke 0.5; ok "放视频时不调暗，之后闲置才调暗" "$a/$($S/bright)/$(flags)" "$b0/0.00/231"
echo 0 > idle; sleep 0.9; ok "一有操作就亮" "$($S/bright)/$(flags)" "$b0/71"
echo 61 > idle; poke 0.5; touch lid; poke 0.5; a=$($S/bright); echo 0 > idle; poke 0.6; b=$($S/bright); rm lid; poke 0.8; ok "调暗时合盖再开盖" "$a/$b/$($S/bright)" "0.00/0.00/$b0"
touch lid; poke 0.5; echo 61 > idle; rm lid; poke 0.6; a=$($S/bright); sleep 1.2; ok "合盖很久再开盖：先亮着，之后才按闲置调暗" "$a/$($S/bright)" "$b0/0.00"
poke_(){ notifyutil -p app.xawake.test.$1; sleep ${2:-0.3}; }
poke_ sleep; a=$(flags)/$(holds); poke_ power 1.5; b=$(flags); echo 0 > idle; poke_ wake 0.8; ok "手动睡眠：放开，电量变化不叫醒，唤醒后恢复" "$a → $b → $(flags)/$($S/bright)" "35/0 → 35 → 71/$b0"
echo 61 > idle; poke 1.4; kill -9 $P; wait $P 2>/dev/null; echo 0 > idle; $S/agent-test --agent & P=$!; sleep 1; ok "调暗时被强杀：重启后变亮" "$($S/bright)" "$b0"
kill $P; wait $P 2>/dev/null; ok "停用后状态清零" "$(notifyutil -g app.xawake.test.status | awk '{print $2}')" "0"
ok "停用后不留声明" "$(pmset -g assertions | grep -c agent-test)" "0"
$S/set1; ok "亮度最终等于原值" "$($S/bright)" "$b0"
/usr/bin/log show --start "$T0" --style compact --predicate '(process == "kernel" AND eventMessage CONTAINS "setClamShell") OR (process == "loginwindow" AND eventMessage CONTAINS "startScreenLock:] | entered") OR subsystem == "app.xawake.mac"' 2>/dev/null | cut -c12-23,28-170 | tail -30
defaults delete app.xawake.test 2>/dev/null; rm -rf $S

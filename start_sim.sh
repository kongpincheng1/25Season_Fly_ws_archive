#!/bin/bash

# 定义会话名称
SESSION="fly_sim"
POST_STOP_WAIT=3

LABELS=("px4" "gz_sim" "MicroXRCEAgent" "ros2" "bridge.sh" "detect" "control")
PATTERNS=(
    '(^|[[:space:]/])px4([[:space:]]|$)'
    '(^|[[:space:]/])gz_sim([[:space:]]|$)'
    '(^|[[:space:]/])MicroXRCEAgent([[:space:]]|$)'
    '(^|[[:space:]/])ros2([[:space:]]|$)'
    '(^|[[:space:]/])bridge\.sh([[:space:]]|$)'
    '(ros2[[:space:]]+run[[:space:]]+detect([[:space:]]|$)|(^|[[:space:]/])detect([[:space:]]|$))'
    '(ros2[[:space:]]+run[[:space:]]+control([[:space:]]|$)|(^|[[:space:]/])control([[:space:]]|$))'
)

# 检查输入参数
ACTION=$1

check_processes() {
    local check_title="$1"
    local session_running=0
    local dirty_count=0

    if [ -z "$check_title" ]; then
        check_title="正在检查残留的飞控相关进程"
    fi

    echo "--- $check_title ---"
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        session_running=1
        echo -e "\033[33m[提示]\033[0m 检测到会话 $SESSION 正在运行，相关进程会显示为[运行中]。"
    fi

    for i in "${!LABELS[@]}"; do
        local label="${LABELS[$i]}"
        local pattern="${PATTERNS[$i]}"
        local count
        count=$(pgrep -af -- "$pattern" 2>/dev/null | wc -l)

        if [ "$count" -gt 0 ]; then
            if [ "$session_running" -eq 1 ]; then
                echo -e "\033[33m[运行中]\033[0m 发现 $count 个 $label 进程正在运行"
            else
                echo -e "\033[31m[残留]\033[0m 发现 $count 个 $label 进程还在运行"
                dirty_count=$((dirty_count + 1))
            fi
        else
            echo -e "\033[32m[干净]\033[0m 没有发现 $label"
        fi
    done

    if [ "$dirty_count" -eq 0 ]; then
        return 0
    fi
    return 1
}

cleanup_process() {
    local label="$1"
    local pattern="$2"

    local pids
    pids=$(pgrep -f -- "$pattern" 2>/dev/null || true)
    if [ -z "$pids" ]; then
        return
    fi

    echo "发现残留 $label，尝试清理..."
    kill -TERM $pids 2>/dev/null || true
    sleep 1

    pids=$(pgrep -f -- "$pattern" 2>/dev/null || true)
    if [ -n "$pids" ]; then
        kill -KILL $pids 2>/dev/null || true
    fi
}

cleanup_all_processes() {
    # 兜底清理，避免 tmux 异常时残留关键进程
    cleanup_process "px4" '(^|[[:space:]/])px4([[:space:]]|$)'
    cleanup_process "gz_sim" '(^|[[:space:]/])gz_sim([[:space:]]|$)'
    cleanup_process "MicroXRCEAgent" '(^|[[:space:]/])MicroXRCEAgent([[:space:]]|$)'
    cleanup_process "bridge.sh" '(^|[[:space:]/])bridge\.sh([[:space:]]|$)'
    cleanup_process "ros_gz_bridge" '(^|[[:space:]/])parameter_bridge([[:space:]]|$)'
    cleanup_process "detect" 'ros2[[:space:]]+run[[:space:]]+detect([[:space:]]|$)'
    cleanup_process "control" 'ros2[[:space:]]+run[[:space:]]+control([[:space:]]|$)'
}

if [ "$ACTION" == "check" ]; then
    check_processes "正在检查残留的飞控相关进程"
    exit $?
fi

# --- 停止逻辑 ---
if [ "$ACTION" == "stop" ]; then
    tmux has-session -t $SESSION 2>/dev/null
    if [ $? == 0 ]; then
        echo "正在停止 2025 Season 飞控系统..."
        # 向所有窗格发送 Ctrl+C，给程序优雅退出的时间
        tmux list-panes -t $SESSION -F "#{pane_id}" | xargs -I {} tmux send-keys -t {} C-c
        sleep 1
        # 强制杀死会话确保干净
        tmux kill-session -t $SESSION
    else
        echo "提示：会话 $SESSION 未运行，继续执行残留进程清理。"
    fi

    cleanup_all_processes

    echo "所有程序已关闭，会话 $SESSION 已释放。"
    echo "等待 $POST_STOP_WAIT 秒后自动复查..."
    sleep "$POST_STOP_WAIT"
    check_processes "停止后进程检查"
    exit 0
fi

# --- 启动逻辑 (默认) ---
tmux has-session -t $SESSION 2>/dev/null
if [ $? == 0 ]; then
    echo "会话 $SESSION 已存在，正在进入..."
    tmux attach-session -t $SESSION
    exit 0
fi

if check_processes "启动前环境检查"; then
    echo "启动前检查通过，环境干净。"
else
    echo "检测到残留进程，尝试自动清理..."
    cleanup_all_processes
    sleep 1

    if check_processes "自动清理后复查"; then
        echo "残留已清理，继续启动。"
    else
        echo "仍有残留进程，已取消启动。请先执行: bash start_sim.sh stop"
        exit 1
    fi
fi

echo "正在初始化 2025 Season 飞控仿真系统..."

# 1. 创建新会话
tmux new-session -d -s $SESSION

# Pane 0: PX4 & Gazebo
tmux send-keys -t $SESSION "cd ~/PX4-1.15.4-2025_Season && make px4_sitl gz_x500_depth" C-m

# 2. 左右分割 -> Pane 1: XRCEAgent
tmux split-window -h -t $SESSION
tmux send-keys -t $SESSION "MicroXRCEAgent udp4 -p 8888" C-m

# 3. 上下分割 Pane 1 -> Pane 2: Bridge
tmux split-window -v -t $SESSION
tmux send-keys -t $SESSION "cd ~/25Season_Fly_ws_archive && ros_env && ./bridge.sh" C-m

# 4. 回到左边并上下分割 -> Pane 3: Detect
tmux select-pane -t $SESSION:0.0
tmux split-window -v -t $SESSION
tmux send-keys -t $SESSION "cd ~/25Season_Fly_ws_archive && ros_env && ros2 run detect detect" C-m

# 5. 在 Detect 下面再分一个 -> Pane 4: Control
tmux split-window -v -t $SESSION
tmux send-keys -t $SESSION "cd ~/25Season_Fly_ws_archive && ros_env && ros2 run control test" C-m

# 自动布局
tmux select-layout -t $SESSION tiled
echo "启动成功！"
tmux attach-session -t $SESSION
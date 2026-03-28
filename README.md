# 2025 Season 飞控与视觉仿真系统开发与运行指南

本文档整理了基于 PX4、Gazebo 和 ROS 2 的仿真系统完整工作流，包含环境配置、编译规范、5 终端启动流程与常见排障方法。

你也可以在以下子仓库中查看更细节的代码说明：

- [control 子仓库](https://github.com/kongpincheng1/Fly_25Season_archive)
- [detect 子仓库](https://github.com/kongpincheng1/Detect_25Season_archive)

视频教程：

- [AcFun 教程视频](https://www.acfun.cn/v/ac48232789?shareUid=77466379?shareUid=77466379)

---

## 一、环境配置（推荐）

建议在 `~/.bashrc` 中配置一个 `ros_env`，用于一键加载 ROS2 与当前工作空间环境。每次开新终端前，先执行：

```bash
ros_env
```

参考 `ros_env` 内容（按你的 ROS 发行版修改）：

```bash
ros_env() {
	source /opt/ros/humble/setup.bash
	source ~/25Season_Fly_ws_archive/install/setup.bash
}
```

如果你使用 uv 虚拟环境，可在该函数里追加激活命令。

---

## 二、首次安装与编译

### 1) 克隆仓库

```bash
git clone --recurse-submodules https://github.com/kongpincheng1/25Season_Fly_ws_archive.git
cd ~/25Season_Fly_ws_archive
```

### 2) 安装 Python 依赖

```bash
pip install -r requirements.txt -i https://pypi.tuna.tsinghua.edu.cn/simple --trusted-host pypi.tuna.tsinghua.edu.cn
```

### 3) 编译工作空间

完整编译：

```bash
colcon build --symlink-install
```

仅重编译核心包（detect/control）时，推荐先清理对应缓存：

```bash
rm -rf build/detect install/detect
rm -rf build/control install/control
colcon build --packages-select detect control --symlink-install
```

如果你当前环境确实需要显式指定 Python（例如 uv 场景），可使用：

```bash
colcon build --packages-select detect control --symlink-install --cmake-args -DPython3_EXECUTABLE=$(which python)
```

编译完成后刷新环境：

```bash
source install/setup.bash
```

---

## 三、系统启动流程（5 个终端）

完整运行本系统需要 5 个终端。建议严格按顺序启动。

### 终端 1：启动底层仿真（PX4 + Gazebo）

```bash
cd ~/PX4-1.15.4-2025_Season
make px4_sitl gz_x500_depth
```

检查点：Gazebo 打开且终端出现 `px4>` 提示。

### 终端 2：启动 PX4-ROS2 通信代理（MicroXRCEAgent）

```bash
MicroXRCEAgent udp4 -p 8888
```

检查点：终端出现 `session established`。

### 终端 3：启动 Gazebo 图像桥接（ros_gz_bridge）

```bash
cd ~/25Season_Fly_ws_archive
ros_env
./bridge.sh
```

说明：该脚本会读取 `bridge_config.yaml`，将 `/camera`、`/depth_camera`、`/camera_info` 从 Gazebo 转为 ROS2 话题。

### 终端 4：启动视觉检测节点（detect）

```bash
cd ~/25Season_Fly_ws_archive
ros_env
ros2 run detect test
```


### 终端 5：启动飞控任务节点（control）

```bash
cd ~/25Season_Fly_ws_archive
ros_env
ros2 run control test
```

说明：该节点订阅 `/target_position` 并向 PX4 的 `/fmu/in/*` 发送控制命令。

---

## 四、关键话题链路

### Gazebo -> ROS2（通过 ros_gz_bridge）

- `/camera`
- `/depth_camera`
- `/camera_info`

### detect 输入输出

- 订阅：`/camera`、`/depth_camera`
- 发布：`/target_position`（geometry_msgs/Point）、`/current_height`（std_msgs/Float32）

### control 与 PX4 通信

- 订阅：`/target_position`
- PX4 输入：`/fmu/in/offboard_control_mode`、`/fmu/in/trajectory_setpoint`、`/fmu/in/vehicle_command`
- PX4 输出：`/fmu/out/vehicle_status`、`/fmu/out/vehicle_local_position` 等

---

## 五、联调检查清单（建议按顺序）

### 1) 检查图像桥接

```bash
ros2 topic list | grep -E "/camera|/depth_camera|/camera_info"
ros2 topic hz /camera
ros2 topic hz /depth_camera
```

### 2) 检查 detect 是否有输出

```bash
ros2 topic echo /target_position
ros2 topic echo /current_height
```

### 3) 检查 PX4 ROS2 通道

```bash
ros2 topic list | grep /fmu/out
ros2 topic echo /fmu/out/vehicle_status
```

---

## 六、常见问题与排障

### 问题 1：`ros2 run control test` 启动失败

排查顺序：

1. 该终端是否执行了 `ros_env`
2. 是否重新 `source install/setup.bash`
3. 是否已执行 `colcon build --symlink-install`
4. `MicroXRCEAgent` 是否已经启动

### 问题 2：detect 无检测结果

排查顺序：

1. `/camera`、`/depth_camera` 是否有数据
2. 桥接终端是否正常运行（`./bridge.sh`）
3. 模型文件是否存在于 `src/detect/models/best_sim.pt`

### 问题 3：Gazebo 有画面但控制不动

排查顺序：

1. `ros2 topic echo /target_position` 是否有点位输出
2. `ros2 topic echo /fmu/out/vehicle_status` 是否正常刷新
3. PX4 SITL、MicroXRCEAgent、control 节点三者是否都在运行

---

## 七、附录：桥接脚本

仓库根目录下已提供桥接脚本：

```bash
./bridge.sh
```

该脚本本质执行：

```bash
ros2 run ros_gz_bridge parameter_bridge --ros-args -p config_file:=bridge_config.yaml
```

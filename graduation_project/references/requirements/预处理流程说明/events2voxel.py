import numpy as np


def events_to_voxel_grid(
    events,
    height,
    width,
    time_window_us,
    start_time_us=None,
    num_bins=5,
):
    """
    将事件流转换为按时间线性插值的Voxel Grid。

    Parameters
    ----------
    events : np.ndarray
        shape = [N, 4]
        每一行为：
            [x, y, t, p]

        x, y : 像素坐标
        t    : 时间戳，单位 us
        p    : 极性，可以是 {0, 1} 或 {-1, +1}

    height : int
        图像高度 H

    width : int
        图像宽度 W

    time_window_us : int or float
        时间窗长度，单位 us
        例如：
            50000 -> 50 ms
            10000 -> 10 ms

    start_time_us : int or float, optional
        当前窗口起始时间。
        如果为 None，则使用 events 中第一个事件的时间戳。

    num_bins : int
        时间通道数，默认 5。

    Returns
    -------
    voxel : np.ndarray
        shape = [num_bins, H, W]
        默认即 [5, H, W]
    """

    voxel = np.zeros(
        (num_bins, height, width),
        dtype=np.float32
    )

    if len(events) == 0:
        return voxel

    # 确定时间窗
    if start_time_us is None:
        start_time_us = events[0, 2]

    end_time_us = start_time_us + time_window_us

    # 提取当前时间窗中的事件
    mask = (
        (events[:, 2] >= start_time_us)
        & (events[:, 2] < end_time_us)
    )

    events_window = events[mask]

    if len(events_window) == 0:
        return voxel

    # 读取 x, y, t, p
    x = events_window[:, 0].astype(np.int64)
    y = events_window[:, 1].astype(np.int64)
    t = events_window[:, 2].astype(np.float64)
    p = events_window[:, 3].astype(np.float32)

    # 如果极性是 0/1
    # 转换成 -1/+1
    if np.all((p == 0) | (p == 1)):
        p = 2.0 * p - 1.0

    # 去除异常坐标
    valid = (x >= 0) & (x < width) & (y >= 0) & (y < height)

    x = x[valid]
    y = y[valid]
    t = t[valid]
    p = p[valid]

    # 时间归一化
    # [t_start, t_end]
    #      ↓
    # [0, num_bins - 1]
    t_norm = (num_bins - 1)* (t - start_time_us)/ time_window_us
    
    # 找左右两个时间 bin
    bin_left = np.floor(t_norm).astype(np.int64)
    bin_right = bin_left + 1

    # 时间线性插值权重
    w_right = t_norm - bin_left
    w_left = 1.0 - w_right

    # 累加左侧时间 bin
    valid_left = (bin_left >= 0) & (bin_left < num_bins)

    np.add.at(
        voxel,
        (
            bin_left[valid_left],
            y[valid_left],
            x[valid_left]
        ),
        p[valid_left] * w_left[valid_left]
    )

    # 累加右侧时间 bin
    valid_right = (
        (bin_right >= 0)
        & (bin_right < num_bins)
    )

    np.add.at(
        voxel,
        (
            bin_right[valid_right],
            y[valid_right],
            x[valid_right]
        ),
        p[valid_right] * w_right[valid_right]
    )

    return voxel

# 这里面并没有归一化，归一化在训练前数据加载时做 除以abs_max.
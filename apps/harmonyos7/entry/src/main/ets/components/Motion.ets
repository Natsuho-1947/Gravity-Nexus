/**
 * GNX 统一轻量交互动效常量：
 * - 稳定性优先：不使用会与 backdropBlur 离屏合成冲突的容器级 TransitionEffect(OPACITY)；
 * - 页签切换使用 Index 顶层同色轻遮罩 120ms 淡出 + 即时挂载；
 * - 侧栏收起、悬停缩放、按压微缩、同步旋转使用独立轻量参数。
 */
export const GNX_ANIM_FAST_MS: number = 120;
export const GNX_ANIM_PAGE_MS: number = 120;
export const GNX_ANIM_SIDEBAR_MS: number = 180;

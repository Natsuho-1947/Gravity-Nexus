/**
 * GNX 统一 macOS 风格动效预设（150–220ms EaseOut / Smooth）：
 * - 克制、轻盈、无过度弹跳，不抢正文阅读注意力；
 * - 页签/视图切换采用非对称过渡（入场淡入微移，退场立即卸载），避免 Column 内双页并存跳动。
 */
export const GNX_ANIM_FAST_MS: number = 150;
export const GNX_ANIM_BASE_MS: number = 190;
export const GNX_ANIM_PANEL_MS: number = 210;

export function pageEnterTransition(): TransitionEffect {
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ y: 6 }))
      .animation({ duration: GNX_ANIM_BASE_MS, curve: Curve.Smooth }),
    TransitionEffect.IDENTITY
  );
}

export function slideDownTransition(): TransitionEffect {
  return TransitionEffect.OPACITY
    .combine(TransitionEffect.translate({ y: -8 }))
    .animation({ duration: GNX_ANIM_PANEL_MS, curve: Curve.Smooth });
}

export function slideUpTransition(): TransitionEffect {
  return TransitionEffect.OPACITY
    .combine(TransitionEffect.translate({ y: 8 }))
    .animation({ duration: GNX_ANIM_BASE_MS, curve: Curve.Smooth });
}

export function popInTransition(): TransitionEffect {
  return TransitionEffect.OPACITY
    .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
    .animation({ duration: GNX_ANIM_BASE_MS, curve: Curve.EaseOut });
}

<script lang="ts">
let counter = 0
</script>

<script setup lang="ts">
// LemonGalaxy 标志：与各端应用图标同一个（深色圆角方块 + 黄绿渐变的星轨弧线 + 中心圆点），
// 画法见 scripts/icons/make_icons.py，按 100×100 换算
withDefaults(defineProps<{ size?: number }>(), { size: 28 })
counter += 1
const bg = `lg-logo-bg-${counter}`
const st = `lg-logo-st-${counter}`
</script>

<template>
  <svg class="brand-logo" viewBox="0 0 100 100" :width="size" :height="size" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient :id="bg" x1="0" y1="0" x2="0" y2="100" gradientUnits="userSpaceOnUse">
        <stop offset="0" stop-color="#1B1F2A" />
        <stop offset="1" stop-color="#0E1016" />
      </linearGradient>
      <linearGradient :id="st" x1="20" y1="20" x2="80" y2="80" gradientUnits="userSpaceOnUse">
        <stop offset="0" stop-color="#F5D90A" />
        <stop offset="1" stop-color="#7BD35A" />
      </linearGradient>
    </defs>
    <path
      d="M36.688 0 L63.312 0 C73.876 0 79.158 0 83.922 1.572 L84.844 1.798 C91.052 4.057 95.943 8.948 98.202 15.156 L98.428 16.078 C100 20.842 100 26.124 100 36.688 L100 63.312 C100 73.876 100 79.158 98.428 83.922 L98.202 84.844 C95.943 91.052 91.052 95.943 84.844 98.202 L83.922 98.428 C79.158 100 73.876 100 63.312 100 L36.688 100 C26.124 100 20.842 100 16.078 98.428 L15.156 98.202 C8.948 95.943 4.057 91.052 1.798 84.844 L1.572 83.922 C0 79.158 0 73.876 0 63.312 L0 36.688 C0 26.124 0 20.842 1.572 16.078 L1.798 15.156 C4.057 8.948 8.948 4.057 15.156 1.798 L16.078 1.572 C20.842 0 26.124 0 36.688 0 Z"
      :fill="`url(#${bg})`"
    />
    <path
      d="M21.809 39.739 A30 30 0 0 1 78.191 39.739 M78.191 60.261 A30 30 0 0 1 21.809 60.261 M56.156 33.086 A18 18 0 0 1 56.156 66.914"
      fill="none"
      :stroke="`url(#${st})`"
      stroke-width="5.5"
      stroke-linecap="round"
    />
    <circle cx="50" cy="50" r="6.5" fill="#F5D90A" />
  </svg>
</template>

<style scoped>
.brand-logo {
  flex: none;
  display: block;
}
</style>

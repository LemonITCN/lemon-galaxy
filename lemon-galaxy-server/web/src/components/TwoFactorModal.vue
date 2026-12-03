<script setup lang="ts">
import { computed, nextTick, reactive, ref, watch } from 'vue'
import { DeleteOutlined, MobileOutlined, PlusOutlined } from '@antdv-next/icons'
import * as api from '@/api'
import type { TotpAuthenticator, TotpSetupResult } from '@/api/types'
import CopyText from '@/components/CopyText.vue'
import InfoTip from '@/components/InfoTip.vue'
import { t } from '@/locales'
import { loadSession } from '@/stores/session'
import { dateTime, fromNow } from '@/utils/format'
import { toast } from '@/utils/feedback'

// 管理员本人的两步验证：验证器列表（每台手机一个）、添加、删除。添加或删除都要当前密码 + 任一个已有验证器的验证码
const open = defineModel<boolean>('open', { default: false })

type Mode = 'list' | 'verify' | 'scan' | 'remove'
const mode = ref<Mode>('list')
const list = ref<TotpAuthenticator[]>([])
const loading = ref(false)
const loadError = ref('')
const busy = ref(false)
const error = ref('')
const otpKey = ref(0)
const setup = ref<TotpSetupResult | null>(null)
const removing = ref<TotpAuthenticator | null>(null)
const form = reactive({ password: '', current: '', name: '', code: '' })

const label = (a: TotpAuthenticator) => a.name || t('twoFactor.unnamed')
const secretGrouped = computed(() => (setup.value?.secret ?? '').replace(/(.{4})/g, '$1 ').trim())
const title = computed(() => {
  if (mode.value === 'remove' && removing.value) return t('twoFactor.removeTitle', { name: label(removing.value) })
  if (mode.value === 'verify') return t('twoFactor.verifyTitle')
  if (mode.value === 'scan') return t('twoFactor.add')
  return t('twoFactor.title')
})

async function load() {
  loading.value = true
  loadError.value = ''
  try {
    list.value = (await api.totpList()).authenticators
  } catch (e) {
    loadError.value = api.errorText(e)
  } finally {
    loading.value = false
  }
}

function reset(to: Mode) {
  mode.value = to
  error.value = ''
  busy.value = false
  otpKey.value++
}

watch(open, (v) => {
  if (!v) return
  Object.assign(form, { password: '', current: '', name: '', code: '' })
  setup.value = null
  removing.value = null
  reset('list')
  load()
})

function startAdd() {
  Object.assign(form, { password: '', current: '', name: '', code: '' })
  reset('verify')
}

function startRemove(a: TotpAuthenticator) {
  removing.value = a
  Object.assign(form, { password: '', current: '' })
  reset('remove')
}

/** 第一步：先核对密码与已有验证码的格式，再生成新二维码（真正的核对在最后一步与新验证码一起做） */
async function toScan() {
  error.value = ''
  if (!form.password || form.current.length !== 6) {
    error.value = t('validation.required', { field: !form.password ? t('twoFactor.password') : t('twoFactor.currentCode') })
    return
  }
  busy.value = true
  try {
    setup.value = await api.totpSetup()
    reset('scan')
  } catch (e) {
    error.value = api.errorText(e)
  } finally {
    busy.value = false
  }
}

async function finishAdd() {
  if (form.code.length !== 6) return
  error.value = ''
  busy.value = true
  try {
    await api.totpAdd(form.code, form.name.trim(), form.password, form.current)
    toast.success(t('twoFactor.added_ok'))
    await Promise.all([load(), loadSession(true)])
    reset('list')
  } catch (e) {
    const code = e instanceof api.ApiError ? e.code : ''
    // 密码或已有验证码不对：回到第一步重填；新验证码不对：清空重输
    if (code === 'password_invalid' || code === 'totp_current_invalid') {
      form.current = ''
      reset('verify')
    } else {
      form.code = ''
      otpKey.value++
    }
    error.value = api.errorText(e)
  } finally {
    busy.value = false
  }
}

async function confirmRemove() {
  if (!removing.value) return
  error.value = ''
  if (!form.password || form.current.length !== 6) {
    error.value = t('validation.required', { field: !form.password ? t('twoFactor.password') : t('twoFactor.currentCode') })
    return
  }
  busy.value = true
  try {
    await api.totpRemove(removing.value.id, form.password, form.current)
    toast.success(t('twoFactor.removed'))
    await Promise.all([load(), loadSession(true)])
    reset('list')
  } catch (e) {
    error.value = api.errorText(e)
    form.current = ''
    otpKey.value++
  } finally {
    busy.value = false
  }
}

function onNewCode(v: string) {
  form.code = v
  if (v.length === 6) nextTick(finishAdd)
}
</script>

<template>
  <a-modal v-model:open="open" :width="480" :footer="null" destroy-on-hidden>
    <template #title>
      <span class="title">
        {{ title }}
        <InfoTip v-if="mode === 'list'" :text="t('twoFactor.info')" />
        <InfoTip v-else-if="mode !== 'scan'" :text="t('twoFactor.verifyInfo')" />
      </span>
    </template>

    <!-- 列表 -->
    <template v-if="mode === 'list'">
      <div v-if="loading && !list.length" class="center"><a-spin /></div>
      <a-result v-else-if="loadError" status="error" :title="t('twoFactor.loadFailed')" :sub-title="loadError">
        <template #extra>
          <a-button @click="load">{{ t('common.retry') }}</a-button>
        </template>
      </a-result>
      <template v-else>
        <div class="list">
          <div v-for="a in list" :key="a.id" class="row">
            <span class="icon"><MobileOutlined /></span>
            <div class="main">
              <div class="name">{{ label(a) }}</div>
              <div class="meta">
                <span>{{ t('twoFactor.added', { date: dateTime(a.created_at) }) }}</span>
                <span class="dot">·</span>
                <a-tooltip v-if="a.last_used_at" :title="dateTime(a.last_used_at, true)">
                  <span>{{ t('twoFactor.lastUsed', { time: fromNow(a.last_used_at) }) }}</span>
                </a-tooltip>
                <span v-else>{{ t('twoFactor.neverUsed') }}</span>
              </div>
            </div>
            <a-tooltip :title="list.length <= 1 ? t('twoFactor.lastOneTip') : undefined">
              <a-button type="text" danger :disabled="list.length <= 1" :aria-label="t('twoFactor.remove')" @click="startRemove(a)">
                <template #icon><DeleteOutlined /></template>
              </a-button>
            </a-tooltip>
          </div>
        </div>
        <a-button block class="add" @click="startAdd">
          <template #icon><PlusOutlined /></template>
          {{ t('twoFactor.add') }}
        </a-button>
      </template>
    </template>

    <!-- 添加第一步 / 删除：确认是本人 -->
    <template v-else-if="mode === 'verify' || mode === 'remove'">
      <a-form layout="vertical" class="form" @submit.prevent="mode === 'verify' ? toScan() : confirmRemove()">
        <a-form-item :label="t('twoFactor.password')" required>
          <a-input-password v-model:value="form.password" autocomplete="current-password" />
        </a-form-item>
        <a-form-item :label="t('twoFactor.currentCode')" required class="last">
          <a-input-otp :key="otpKey" v-model:value="form.current" :length="6" input-mode="numeric" />
        </a-form-item>
      </a-form>
      <a-alert v-if="mode === 'remove'" type="warning" show-icon :title="t('twoFactor.removeInfo')" class="note" />
      <a-alert v-if="error" type="error" show-icon :title="error" class="err" />
      <div class="actions">
        <a-button @click="reset('list')">{{ t('twoFactor.back') }}</a-button>
        <a-button v-if="mode === 'verify'" type="primary" :loading="busy" @click="toScan">{{ t('twoFactor.next') }}</a-button>
        <a-button v-else type="primary" danger :loading="busy" @click="confirmRemove">{{ t('twoFactor.removeConfirm') }}</a-button>
      </div>
    </template>

    <!-- 添加第二步：扫码、起名、输入新验证码 -->
    <template v-else-if="mode === 'scan' && setup">
      <div class="step-title">{{ t('twoFactor.scan') }}</div>
      <div class="qr-row">
        <div class="qr">
          <a-qrcode :value="setup.otpauth_uri" :size="168" :bordered="false" color="#111418" bg-color="#FFFFFF" error-level="M" />
        </div>
      </div>
      <div class="secret-label">{{ t('totpBind.secret') }}</div>
      <CopyText :text="setup.secret" :display="secretGrouped" mono block />
      <a-form layout="vertical" class="form" @submit.prevent="finishAdd">
        <a-form-item :label="t('twoFactor.name')">
          <a-input v-model:value="form.name" :maxlength="40" :placeholder="t('twoFactor.namePlaceholder')" />
        </a-form-item>
        <a-form-item :label="t('twoFactor.newCode')" required class="last">
          <a-input-otp :key="otpKey" v-model:value="form.code" :length="6" input-mode="numeric" @change="onNewCode" />
        </a-form-item>
      </a-form>
      <a-alert v-if="error" type="error" show-icon :title="error" class="err" />
      <div class="actions">
        <a-button @click="reset('verify')">{{ t('twoFactor.back') }}</a-button>
        <a-button type="primary" :loading="busy" :disabled="form.code.length !== 6" @click="finishAdd">{{ t('twoFactor.finish') }}</a-button>
      </div>
    </template>
  </a-modal>
</template>

<style scoped>
.title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.center {
  display: flex;
  justify-content: center;
  padding: 32px 0;
}
.list {
  margin-top: 6px;
  border: 1px solid var(--lg-border-soft);
  border-radius: 10px;
  overflow: hidden;
}
.row {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px 10px 12px 14px;
}
.row + .row {
  border-top: 1px solid var(--lg-border-soft);
}
.icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 34px;
  height: 34px;
  border-radius: 9px;
  background: rgba(127, 127, 127, 0.1);
  color: var(--lg-text-2);
  font-size: 17px;
  flex: none;
}
.main {
  flex: 1;
  min-width: 0;
}
.name {
  font-weight: 600;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.meta {
  margin-top: 2px;
  font-size: 12.5px;
  color: var(--lg-text-3);
}
.dot {
  margin: 0 6px;
}
.add {
  margin-top: 14px;
}
.form {
  margin-top: 10px;
}
.last {
  margin-bottom: 0;
}
.form :deep(.ant-otp) {
  justify-content: space-between;
  width: 100%;
}
.step-title {
  font-weight: 600;
  margin: 8px 0 12px;
}
.qr-row {
  display: flex;
  justify-content: center;
  margin-bottom: 14px;
}
.qr {
  padding: 10px;
  background: #fff;
  border-radius: 10px;
  border: 1px solid var(--lg-border-soft);
}
.secret-label {
  font-size: 12.5px;
  color: var(--lg-text-3);
  margin-bottom: 6px;
}
.note,
.err {
  margin-top: 14px;
}
.actions {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  margin-top: 18px;
}
</style>

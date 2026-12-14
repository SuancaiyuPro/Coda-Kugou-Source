/*!
 * @name Coda MusicBot 酷狗
 * @description 使用自己的酷狗登录会话，返回通过检查的普通音频地址
 * @version 0.2.0
 */
(() => {
  'use strict'
  const { EVENT_NAMES, request, on, send } = globalThis.lx
  const origin = __CODA_ORIGIN__
  const key = __CODA_SOURCE_KEY__
  const qualities = ['128k', '320k', 'flac', 'flac24bit']

  on(EVENT_NAMES.request, ({ action, source, info }) => {
    if (action !== 'musicUrl' || source !== 'kg' || !info || !info.musicInfo) {
      return Promise.reject(new Error('仅支持酷狗歌曲音源'))
    }
    const track = info.musicInfo
    const time = /^(\d+):(\d{2})$/.exec(String(track.interval || ''))
    const duration = time && Number(time[2]) < 60 ? Number(time[1]) * 60 + Number(time[2]) : 0
    const hash = String(track.hash || '')
    if (!duration || !/^[a-f\d]{32}$/i.test(hash)) {
      return Promise.reject(new Error('缺少酷狗歌曲标识或时长'))
    }
    return new Promise((resolve, reject) => {
      request(origin + '/resolve', {
        method: 'POST',
        timeout: 19500,
        headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ hash, duration, quality: info.type }),
      }, (error, response, body) => {
        if (error) return reject(new Error('无法连接 MusicBot 音源服务'))
        let result = body === undefined ? response && response.body : body
        if (typeof result === 'string') {
          try { result = JSON.parse(result) } catch (_) { result = null }
        }
        if (!response || response.statusCode !== 200 || !result || typeof result.url !== 'string'
          || !result.url.startsWith('https://')) {
          return reject(new Error(result && result.error ? result.error : 'MusicBot 没有返回可用音源'))
        }
        resolve(result.url)
      })
    })
  })

  send(EVENT_NAMES.inited, {
    status: true,
    openDevTools: false,
    sources: { kg: { name: '酷狗音乐', type: 'music', actions: ['musicUrl'], qualitys: qualities } },
  })
})()

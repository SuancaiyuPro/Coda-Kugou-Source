/*!
 * @name Coda 酷狗公开音源
 * @description 酷狗优先。备用来源严格匹配歌名、歌手、混音版本与时长。只返回普通完整音频。
 * @version 0.1.0
 * @author Coda-Kugou-Source
 * @homepage https://github.com/SuancaiyuPro/Coda-Kugou-Source
 */
(() => {
  'use strict'

  const { EVENT_NAMES, request, on, send } = globalThis.lx
  const kugouAPI = 'https://m.kugou.com/app/i/getSongInfo.php'
  const neteaseAPI = 'https://music.163.com/api'
  const audiusAPI = 'https://api.audius.co/v1'
  const qualities = ['128k', '320k', 'flac']
  const qualityRank = { '128k': 1, '320k': 2, flac: 3 }

  function http(url, options = {}) {
    return new Promise((resolve, reject) => {
      request(url, { method: 'GET', timeout: 2400, ...options }, (error, response, body) => {
        if (error) return reject(error)
        if (!response || response.statusCode < 200 || response.statusCode >= 300) {
          return reject(new Error('音源请求失败'))
        }
        resolve({ response, body: body === undefined ? response.body : body })
      })
    })
  }

  async function json(url) {
    const { body } = await http(url)
    return typeof body === 'string' ? JSON.parse(body) : body
  }

  function normalized(value) {
    return String(value || '').normalize('NFKC').toLowerCase()
      .replace(/[\s\u3000()（）\[\]【】{}·・_.,，。:：/\\-]/g, '')
  }

  function artists(value) {
    const list = Array.isArray(value) ? value : String(value || '').split(/[、,&，＆]/)
    return Array.from(new Set(list.map(normalized).filter(Boolean))).sort().join('|')
  }

  function seconds(value) {
    const parts = /^(\d+):(\d{2})$/.exec(String(value || ''))
    if (parts && Number(parts[2]) < 60) return Number(parts[1]) * 60 + Number(parts[2])
    const result = Number(value)
    return Number.isFinite(result) && result > 0 ? result : 0
  }

  function similarDuration(a, b) {
    return a > 0 && b > 0 && Math.abs(a - b) <= Math.max(2, a * 0.02)
  }

  function matches(track, name, singer, duration) {
    const artistNames = artists(track.singer)
    return Boolean(artistNames && normalized(track.name))
      && normalized(track.name) === normalized(name)
      && artistNames === artists(singer)
      && similarDuration(seconds(track.interval), duration)
  }

  function publicHttps(url) {
    return typeof url === 'string' && /^https:\/\/(?:[a-z0-9-]+\.)+[a-z]{2,}(?::443)?\//i.test(url)
      && !/[\s\\#]/.test(url)
  }

  function header(response, name) {
    const headers = response.headers || {}
    const key = Object.keys(headers).find(key => key.toLowerCase() === name)
    return key === undefined ? '' : String(headers[key])
  }

  async function range(url, offset) {
    const end = offset + 4095
    const { response, body } = await http(url, {
      binary: true,
      headers: { Range: 'bytes=' + offset + '-' + end },
    })
    const match = /^bytes (\d+)-(\d+)\/(\d+)$/i.exec(header(response, 'content-range'))
    if (response.statusCode !== 206 || !match || Number(match[1]) !== offset
      || Number(match[2]) < offset || Number(match[2]) > end
      || Number(match[3]) <= Number(match[2]) || !body || body.length < 4) {
      throw new Error('音源未返回可校验的音频分段')
    }
    return { bytes: body, size: Number(match[3]) }
  }

  function mp3Bitrate(bytes, offset) {
    if (offset + 4 > bytes.length || bytes[offset] !== 0xff || (bytes[offset + 1] & 0xe0) !== 0xe0) return 0
    const version = (bytes[offset + 1] >> 3) & 3
    const layer = (bytes[offset + 1] >> 1) & 3
    const index = (bytes[offset + 2] >> 4) & 15
    const rate = (bytes[offset + 2] >> 2) & 3
    if (version === 1 || layer !== 1 || rate === 3) return 0
    const rates = version === 3
      ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
      : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
    return rates[index]
  }

  function flacDuration(bytes) {
    if (bytes.length < 42 || bytes[0] !== 102 || bytes[1] !== 76 || bytes[2] !== 97 || bytes[3] !== 67
      || (bytes[4] & 127) !== 0 || bytes[5] !== 0 || bytes[6] !== 0 || bytes[7] !== 34) return 0
    const sampleRate = bytes[18] * 4096 + bytes[19] * 16 + (bytes[20] >> 4)
    const samples = (bytes[21] & 15) * 4294967296 + bytes[22] * 16777216
      + bytes[23] * 65536 + bytes[24] * 256 + bytes[25]
    return sampleRate > 0 ? samples / sampleRate : 0
  }

  async function verify(url, duration) {
    if (!publicHttps(url)) throw new Error('没有可校验的 HTTPS 音频地址')
    let { bytes, size } = await range(url, 0)
    const decodedDuration = flacDuration(bytes)
    if (decodedDuration) {
      if (!similarDuration(duration, decodedDuration)) throw new Error('FLAC 时长不匹配')
      return qualityRank.flac
    }
    let offset = 0
    if (bytes[0] === 73 && bytes[1] === 68 && bytes[2] === 51 && bytes.length >= 10) {
      if (Array.from(bytes.slice(6, 10)).some(byte => byte >= 128)) throw new Error('ID3 标签无效')
      offset = 10 + bytes[6] * 2097152 + bytes[7] * 16384 + bytes[8] * 128 + bytes[9]
      if (bytes[3] === 4 && (bytes[5] & 16)) offset += 10
      if (offset > 16 * 1024 * 1024 || offset + 4 >= size) throw new Error('ID3 标签超出音频范围')
    }
    let frameOffset = offset
    if (offset + 4 > bytes.length) {
      const next = await range(url, offset)
      if (next.size !== size) throw new Error('音源文件大小已变化')
      bytes = next.bytes
      frameOffset = 0
    }
    const bitrate = mp3Bitrate(bytes, frameOffset)
    const averageBitrate = (size - offset) * 8 / duration / 1000
    if (!bitrate || averageBitrate < 56 || averageBitrate > 330) throw new Error('音源疑似试听、加密或不完整')
    return averageBitrate >= 256 ? qualityRank['320k'] : qualityRank['128k']
  }

  async function kugou(track) {
    const hash = String(track.hash || '')
    if (!/^[a-f\d]{32}$/i.test(hash)) return null
    const result = await json(kugouAPI + '?cmd=playInfo&hash=' + hash)
    if (!result || ![1, 200].includes(Number(result.status)) || Number(result.errcode || 0) !== 0
      || String(result.hash || '').toLowerCase() !== hash.toLowerCase()
      || Number(result.pay_type || 0) !== 0
      || ![undefined, 0, '0', false, 'false'].includes(result.is_free_part)) return null
    const rawDuration = Number(result.timeLength || result.timelength)
    const duration = rawDuration > 10000 ? rawDuration / 1000 : rawDuration
    const audioArtists = result.author_name || result.singerName
    if (!matches(track, result.songName || result.songname, audioArtists, duration)) return null
    return result.url
  }

  async function netease(track) {
    const id = String(track.songmid || '')
    if (!/^\d{1,15}$/.test(id)) return null
    const result = await json(neteaseAPI + '/song/detail/?ids=%5B' + id + '%5D')
    const song = result && Array.isArray(result.songs) && result.songs.find(entry => String(entry.id) === id)
    if (!song || song.fee !== 0 || (typeof song.status === 'number' && song.status < 0)
      || !matches(track, song.name, (song.artists || []).map(artist => artist.name), Number(song.duration) / 1000)) return null
    return 'https://music.163.com/song/media/outer/url?id=' + id + '.mp3'
  }

  async function audius(track) {
    const query = encodeURIComponent(String(track.name) + ' ' + String(track.singer))
    const result = await json(audiusAPI + '/tracks/search?only_downloadable=true&limit=10&query=' + query)
    if (!result || !Array.isArray(result.data)) return null
    const song = result.data.find(entry => entry && entry.user
      && entry.is_downloadable === true && entry.is_download_gated !== true
      && matches(track, entry.title, entry.user.name, Number(entry.duration))
      && /^[a-z\d]{1,32}$/i.test(String(entry.id)))
    return song ? audiusAPI + '/tracks/' + song.id + '/download' : null
  }

  async function resolve(source, track, quality) {
    const duration = seconds(track.interval)
    if (!duration || !normalized(track.name) || !artists(track.singer)) {
      throw new Error('缺少歌名、歌手或时长，无法核对版本')
    }
    const byPlatform = source === 'kg' ? kugou : netease
    const candidates = await Promise.allSettled([byPlatform(track), audius(track)])
    const wanted = qualityRank[quality] || qualityRank['128k']
    let fallback = null
    for (const candidate of candidates) {
      if (candidate.status !== 'fulfilled' || !candidate.value) continue
      try {
        const rank = await verify(candidate.value, duration)
        if (rank === wanted) return candidate.value
        if (rank < wanted && (!fallback || rank > fallback.rank)) {
          fallback = { rank, url: candidate.value }
        }
      } catch (_) {
        // Coda will also decode the whole file and compare the duration at save time.
      }
    }
    if (fallback) return fallback.url
    throw new Error('没有找到同一版本的公开完整音源，可能是会员曲目、试听或加密格式')
  }

  on(EVENT_NAMES.request, ({ action, source, info }) => {
    if (action !== 'musicUrl' || !['kg', 'wy'].includes(source) || !info || !info.musicInfo) {
      return Promise.reject(new Error('不支持此音源请求'))
    }
    return resolve(source, info.musicInfo, info.type)
  })

  send(EVENT_NAMES.inited, {
    status: true,
    openDevTools: false,
    sources: {
      kg: { name: '酷狗音乐', type: 'music', actions: ['musicUrl'], qualitys: qualities },
      wy: { name: '网易云音乐', type: 'music', actions: ['musicUrl'], qualitys: qualities },
    },
  })
})()

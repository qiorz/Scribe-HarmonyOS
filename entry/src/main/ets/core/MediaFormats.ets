// FFmpeg reports the first name of a demuxer family (e.g. mov,mp4,m4a,…).
class MediaFormat {
  suffix: string
  container: string
  constructor(suffix: string, container: string) {
    this.suffix = suffix
    this.container = container
  }
}

const audioFormats: MediaFormat[] = [
  new MediaFormat('wav', 'wav'), new MediaFormat('mp3', 'mp3'), new MediaFormat('flac', 'flac'),
  new MediaFormat('m4a', 'mov'), new MediaFormat('aac', 'aac'), new MediaFormat('ogg', 'ogg'),
  new MediaFormat('opus', 'ogg'), new MediaFormat('mka', 'matroska')
]
const videoFormats: MediaFormat[] = [
  new MediaFormat('mp4', 'mov'), new MediaFormat('mov', 'mov'), new MediaFormat('m4v', 'mov'),
  new MediaFormat('mkv', 'matroska'), new MediaFormat('webm', 'matroska'), new MediaFormat('ts', 'mpegts')
]
const mediaFormats: MediaFormat[] = audioFormats.concat(videoFormats)
export const mediaFilter: string = '音视频|' + mediaFormats.map((f: MediaFormat) => '.' + f.suffix).join(',')

function describeFormats(formats: MediaFormat[]): string {
  return formats.map((f: MediaFormat) => f.suffix.toUpperCase()).join('、')
}
export const mediaHint: string = '音频：' + describeFormats(audioFormats) + '\n视频：' + describeFormats(videoFormats)

export function expectedContainer(name: string): string {
  const dot = name.lastIndexOf('.')
  const suffix = dot > 0 ? name.slice(dot + 1).toLowerCase() : ''
  const format = mediaFormats.find((f: MediaFormat) => f.suffix === suffix)
  if (!format) throw new Error('不支持此文件后缀，请选择以下格式：\n' + mediaHint)
  return format.container
}

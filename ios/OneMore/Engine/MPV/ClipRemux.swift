import Foundation
import Libavcodec
import Libavformat
import Libavutil

/// Вырезание отрезка без перекодирования: пакеты переносятся как есть.
/// Начало встаёт на ключевой кадр не позже A. Блокирует, вызывать с фонового потока.
enum ClipRemux {
    struct Failure: Error { let step: String }

    /// MP4 берётся, только если «Фото» его примет; иначе остаётся MKV.
    static func fitsMP4(_ source: URL) -> Bool {
        var input: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&input, source.path, nil, nil) >= 0, let ic = input else { return false }
        defer { avformat_close_input(&input) }
        guard avformat_find_stream_info(ic, nil) >= 0 else { return false }
        return (0..<Int(ic.pointee.nb_streams)).allSatisfy {
            let codec = ic.pointee.streams[$0]!.pointee.codecpar.pointee
            if codec.codec_type == AVMEDIA_TYPE_VIDEO {
                return codec.codec_id == AV_CODEC_ID_H264 || codec.codec_id == AV_CODEC_ID_HEVC
            }
            if codec.codec_type == AVMEDIA_TYPE_AUDIO {
                return codec.codec_id == AV_CODEC_ID_AAC || codec.codec_id == AV_CODEC_ID_AC3
            }
            return true
        }
    }

    /// Длина файла для списка: без декодирования.
    static func duration(_ source: URL) -> Double? {
        var input: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&input, source.path, nil, nil) >= 0, let ic = input else { return nil }
        defer { avformat_close_input(&input) }
        guard avformat_find_stream_info(ic, nil) >= 0, ic.pointee.duration > 0 else { return nil }
        return Double(ic.pointee.duration) / Double(AV_TIME_BASE)
    }

    static func export(source: URL, from start: Double, to end: Double, output: URL) throws {
        var input: UnsafeMutablePointer<AVFormatContext>?
        var options: OpaquePointer?
        av_dict_set(&options, "protocol_whitelist", "file,crypto,data", 0)
        defer { av_dict_free(&options) }
        guard avformat_open_input(&input, source.path, nil, &options) >= 0, let ic = input else { throw Failure(step: "open") }
        defer { avformat_close_input(&input) }
        guard avformat_find_stream_info(ic, nil) >= 0 else { throw Failure(step: "info") }

        var outputContext: UnsafeMutablePointer<AVFormatContext>?
        let format = output.pathExtension == "mp4" ? "mp4" : "matroska"
        guard avformat_alloc_output_context2(&outputContext, nil, format, output.path) >= 0, let oc = outputContext else {
            throw Failure(step: "alloc")
        }
        var finished = false
        defer {
            if oc.pointee.pb != nil { avio_closep(&oc.pointee.pb) }
            avformat_free_context(oc)
            if !finished { try? FileManager.default.removeItem(at: output) }
        }

        var map = [Int32](repeating: -1, count: Int(ic.pointee.nb_streams))
        var video: Int32 = -1
        var count: Int32 = 0
        for i in 0..<Int(ic.pointee.nb_streams) {
            let stream = ic.pointee.streams[i]!
            let parameters = stream.pointee.codecpar!
            let kind = parameters.pointee.codec_type
            // Обложка это тоже «видео», но из одного кадра.
            if stream.pointee.disposition & AV_DISPOSITION_ATTACHED_PIC != 0 { continue }
            guard kind == AVMEDIA_TYPE_VIDEO || kind == AVMEDIA_TYPE_AUDIO
                    || (kind == AVMEDIA_TYPE_SUBTITLE && format == "matroska") else { continue }
            guard let out = avformat_new_stream(oc, nil),
                  avcodec_parameters_copy(out.pointee.codecpar, parameters) >= 0 else { throw Failure(step: "stream") }
            out.pointee.codecpar.pointee.codec_tag = 0
            if format == "mp4" && parameters.pointee.codec_id == AV_CODEC_ID_HEVC {
                // hvc1: с меткой hev1 «Фото» HEVC не принимает.
                out.pointee.codecpar.pointee.codec_tag = 0x31637668
            }
            out.pointee.time_base = stream.pointee.time_base
            out.pointee.disposition = stream.pointee.disposition
            av_dict_copy(&out.pointee.metadata, stream.pointee.metadata, 0)
            if kind == AVMEDIA_TYPE_VIDEO && video < 0 { video = Int32(i) }
            map[i] = count
            count += 1
        }
        guard count > 0 else { throw Failure(step: "streams") }
        guard avio_open(&oc.pointee.pb, output.path, AVIO_FLAG_WRITE) >= 0 else { throw Failure(step: "create") }
        guard avformat_write_header(oc, nil) >= 0 else { throw Failure(step: "header") }

        let second = Double(AV_TIME_BASE)
        let zero = ic.pointee.start_time == Int64.min ? 0 : Double(ic.pointee.start_time) / second
        let target = Int64((start + zero) * second)
        _ = avformat_seek_file(ic, -1, Int64.min, target, target, 0)

        var packet = av_packet_alloc()
        defer { av_packet_free(&packet) }
        guard let p = packet else { throw Failure(step: "packet") }
        // Всё отсчитывается от первого ключевого кадра.
        var origin: Double?
        var done = Set<Int32>()
        var written = 0
        while av_read_frame(ic, p) >= 0 {
            defer { av_packet_unref(p) }
            let index = Int(p.pointee.stream_index)
            guard index < map.count, map[index] >= 0 else { continue }
            let inStream = ic.pointee.streams[index]!
            let base = av_q2d(inStream.pointee.time_base)
            let stamp = p.pointee.pts != Int64.min ? p.pointee.pts : p.pointee.dts
            guard stamp != Int64.min else { continue }
            let time = Double(stamp) * base
            if origin == nil {
                if video >= 0 && (Int32(index) != video || p.pointee.flags & AV_PKT_FLAG_KEY == 0) { continue }
                origin = time
            }
            guard let origin else { continue }
            // Порядок декодирования: конец проверяется по dts, иначе теряются кадры перед концом.
            let decode = p.pointee.dts != Int64.min ? Double(p.pointee.dts) * base : time
            if decode - zero > end {
                done.insert(Int32(index))
                if done.count >= Int(count) || decode - zero > end + 3 { break }
                continue
            }
            if time < origin - 0.001 && Int32(index) != video { continue }
            let shift = Int64((origin / base).rounded())
            if p.pointee.pts != Int64.min { p.pointee.pts -= shift }
            if p.pointee.dts != Int64.min { p.pointee.dts -= shift }
            let outStream = oc.pointee.streams[Int(map[index])]!
            av_packet_rescale_ts(p, inStream.pointee.time_base, outStream.pointee.time_base)
            p.pointee.stream_index = map[index]
            p.pointee.pos = -1
            if av_interleaved_write_frame(oc, p) >= 0 { written += 1 }
        }
        guard written > 0, av_write_trailer(oc) >= 0 else { throw Failure(step: "write") }
        finished = true
    }
}

import CoreVideo
import EditCore
import Foundation
import Metal
import os

/// One picture of a media file, as the decoder gives it: still YCbCr and unrotated for most videos.
public struct SourceFrame: @unchecked Sendable {
    public enum Planes {
        /// Premultiplied, gamma-encoded RGBA.
        case rgba(MTLTexture)
        /// 8- or 10-bit YCbCr in two planes.
        case yuv(luma: MTLTexture, chroma: MTLTexture)
    }
    public enum Transfer: Int, Sendable {
        case sdr, hlg, pq
        /// Recordings of the screen.
        case srgb
        public var isHDR: Bool { self == .hlg || self == .pq }
    }
    public enum Primaries: Int, Sendable { case bt709, p3, bt2020 }
    public enum Matrix: Sendable { case bt601, bt709, bt2020 }

    public var planes: Planes
    /// Stored size, before rotation.
    public var width: Int
    public var height: Int
    /// Quarter turns clockwise that show it upright.
    public var turns = 0
    public var mirrored = false
    /// Parts of it are see-through (PNG, ProRes 4444).
    public var hasAlpha = false
    public var matrix = Matrix.bt709
    public var fullRange = false
    public var tenBit = false
    /// Video keeps fewer samples of color than of brightness. How far each of them sits from the middle of the pixels it stands for, in
    /// pixels: at their left edge in most video, in the middle in JPEG pictures.
    public var colorOffset = Vec2.zero
    /// Every other line was taken a moment later, which shows as teeth on what moves until it is put right.
    public var isInterlaced = false
    public var transfer = Transfer.sdr
    public var primaries = Primaries.bt709
    /// The same for the same picture: media and frame number. Lets the engine reuse work.
    public var identity: Int
    /// Which picture of a film it is.
    public struct Place: Sendable {
        /// The film, the number in it, and how many it has.
        public var film: Int, number: Int, count: Int
        /// Pictures per second.
        public var rate: Double
    }
    /// For what goes on from frame to frame. Photos have none.
    public var place: Place?
    /// Not the picture that was asked for, only one near it, because that one takes longer (while scrubbing). What is made with it isn't kept.
    public var isStandIn = false
    /// Where it is shown, when the footage is steadied. What is found in the picture has to go along.
    var moved: Moved?
    /// Set where a moment between it and the next one is shown: what is looked for in it has to be looked for in both.
    var between: Between?
    /// Keeps the decoder's memory alive while the picture is used.
    public var owner: AnyObject?
    /// For analysis that reads the picture on the CPU (subject cutout).
    public var pixels: CVPixelBuffer?

    public init(planes: Planes, width: Int, height: Int, identity: Int) { self.planes = planes; self.width = width; self.height = height; self.identity = identity }

    public var uprightWidth: Int { turns % 2 == 0 ? width : height }
    public var uprightHeight: Int { turns % 2 == 0 ? height : width }
}

/// Where the renderer gets pictures of media files. `MediaPool` is the real one.
public protocol MediaSource: AnyObject, Sendable {
    /// The picture showing `time` seconds into a video, or an image (any time). `viewer` tells decoders apart: clips that play
    /// the same file at different times each keep their own place in it. `longSide` is how large it needs to be (images only).
    /// nil when the file is missing or unreadable.
    func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame?
    /// Effects will ask for what a clip showed before, too, back to `from`. Said before the picture at `to` is asked for: what is decoded on the way
    /// there is worth keeping then.
    func expect(_ item: MediaItem, project: ID, from: Double, to: Double, viewer: ID)
    /// Whether it is of use to say so now, and for what.
    var expecting: Expecting { get }
    /// The picture of a video if it happens to be decoded already. Doesn't wait, and nobody goes to get it.
    func ready(_ item: MediaItem, project: ID, at time: Double) -> SourceFrame?
    /// Where a time is between two pictures of a video: when the next one appears, how far on the way to it the time is (0…1), and how many
    /// pictures a second it has, 0 when they are unevenly spaced. nil when nothing comes after it. Decodes nothing.
    func way(_ item: MediaItem, project: ID, at time: Double) -> (next: Double, part: Double, rate: Double)?
    /// A picture of a video by its number (`SourceFrame.place`). Waits until it is there; nil when there is none.
    func frame(_ item: MediaItem, project: ID, number: Int, viewer: ID) -> SourceFrame?
}
/// What somebody asks for who says beforehand what effects need: single pictures, or all of a film one after the other.
public enum Expecting: Sendable { case nothing, single, film }
public extension MediaSource {
    func expect(_ item: MediaItem, project: ID, from: Double, to: Double, viewer: ID) {}
    var expecting: Expecting { .nothing }
    func ready(_ item: MediaItem, project: ID, at time: Double) -> SourceFrame? { nil }
    func way(_ item: MediaItem, project: ID, at time: Double) -> (next: Double, part: Double, rate: Double)? { nil }
    func frame(_ item: MediaItem, project: ID, number: Int, viewer: ID) -> SourceFrame? { nil }
}
/// Gets other pictures of a frame's film, by their numbers.
public typealias FilmPictures = @Sendable (Int) -> SourceFrame?

/// What the renderer asks about the sound (for sound-reactive effects and expressions).
public protocol SoundSource: AnyObject, Sendable {
    /// How loud a composition is around a time, 0…1.
    func loudness(_ project: Project, comp: ID, at t: Double) -> Double
    /// 64 bands from low to high (0…1), and 64 waveform samples (-1…1).
    func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float])
}

/// Finds the person or main subject of a picture. Throws when it couldn't look for them: the next time that may work.
public protocol SubjectSource: AnyObject, Sendable {
    /// White where the subject is, or nil when nothing was found.
    func subject(of frame: SourceFrame, device: MTLDevice) throws -> MTLTexture?
    /// Every face in it, the main one first. The frames of its film around it help to find them. When it has to be `quick`, only those that are known
    /// already do: it `isSure` when that made no difference.
    func faces(of frame: SourceFrame, film: FilmPictures?, quick: Bool, device: MTLDevice) throws -> (list: [FacePlace], isSure: Bool)
    /// This one will be asked for in a moment: there is time to look at it before.
    func expect(_ frame: SourceFrame, device: MTLDevice)
}
public extension SubjectSource {
    func faces(of frame: SourceFrame, film: FilmPictures?, quick: Bool, device: MTLDevice) -> (list: [FacePlace], isSure: Bool) { ([], true) }
    func expect(_ frame: SourceFrame, device: MTLDevice) {}
}

/// Mixed sound for exports.
public protocol SoundMixing: AnyObject, Sendable {
    /// `count` pairs of left and right samples (48,000 a second) of a composition, from `start` seconds on.
    func mix(_ project: Project, comp: ID, from start: Double, count: Int) -> [Float]
}

/// Counts what changes outside of projects: files on disk, looks. Pictures of whole compositions made before may be out of date then.
enum Outside {
    private static let count = OSAllocatedUnfairLock(initialState: 0)
    static var changes: Int { count.withLock { $0 } }
    static func changed() { count.withLock { $0 += 1 } }
}

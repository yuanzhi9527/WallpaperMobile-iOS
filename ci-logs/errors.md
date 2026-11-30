# 编译错误摘要

- 时间：2026-11-30 08:51:21 UTC
- Xcode：Xcode 26.3
- 提交：`a45fbcb471582be2e8d8ed6a9aa2990db9e6990e`

```text
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Core/Models.swift:177:8: error: type 'SavedItem' does not conform to protocol 'Encodable'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Core/Models.swift:177:8: error: type 'SavedItem' does not conform to protocol 'Hashable'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Features/Export/LivePhotoBuilder.swift:113:48: error: value of type 'AVAssetWriter' has no member 'currentTime'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Features/Export/LivePhotoBuilder.swift:52:62: error: conditional downcast to CoreFoundation type 'CMFormatDescription' will always succeed
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Features/Export/LivePhotoBuilder.swift:81:33: error: type 'AVMetadataIdentifier?' has no member 'quickTimeMetadataStillImageTime'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Features/Export/WallpaperExporter.swift:114:61: error: cannot convert value of type 'CMTime' to expected argument type 'Double'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamMessages.swift:167:29: error: cannot pass immutable value as inout argument: 'littleEndian' is a get-only property
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamMessages.swift:168:29: error: cannot pass immutable value as inout argument: 'littleEndian' is a get-only property
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamMessages.swift:340:61: error: cannot convert value of type '(Int) -> Data?' to expected argument type 'Data'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamMessages.swift:362:47: error: cannot convert value of type '(Int) -> Data?' to expected argument type 'Data'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamMessages.swift:427:37: error: cannot convert value of type '(Int) -> Data?' to expected argument type 'Data'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/SteamSession.swift:313:94: error: conflicting arguments to generic parameter 'T' ('Data.Element' vs. 'Int32')
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/WorkshopDownloader.swift:101:48: error: value of optional type 'WorkshopProject?' must be unwrapped to refer to member 'file' of wrapped base type 'WorkshopProject'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Steam/WorkshopDownloader.swift:101:85: error: value of optional type 'WorkshopProject?' must be unwrapped to refer to member 'file' of wrapped base type 'WorkshopProject'
/Users/runner/work/WallpaperMobile-iOS/WallpaperMobile-iOS/WallpaperMobile/Store/DiscoverModel.swift:129:25: error: assigning a property to itself
```

#import <Foundation/Foundation.h>
#include <taglib/fileref.h>
#include <taglib/tpropertymap.h>
#include <algorithm>

namespace {
NSString* native(const TagLib::String& text) {
    const auto utf8 = text.to8Bit(true);
    return [[NSString alloc] initWithBytes:utf8.data() length:utf8.size() encoding:NSUTF8StringEncoding];
}

bool isFront(const TagLib::VariantMap& picture) {
    const auto type = picture.value("pictureType").toString();
    return type.isEmpty() || type == "Front Cover";
}

NSArray<NSString*>* fields() {
    return @[@"TITLE", @"ARTIST", @"ALBUM", @"ALBUMARTIST", @"COMPOSER", @"GENRE", @"DATE",
             @"TRACKNUMBER", @"DISCNUMBER", @"COPYRIGHT", @"COMMENT"];
}
}

extern "C" __attribute__((visibility("default"))) void* audio_tags_read(const char* path) {
    @autoreleasepool {
        try {
            TagLib::FileRef file(path, false);
            if (file.isNull() || !file.file()->isValid()) return nullptr;
            const auto properties = file.properties();
            NSMutableDictionary* text = [NSMutableDictionary dictionary];
            for (NSString* key in fields()) {
                TagLib::String field(key.UTF8String);
                // Pass tag values as arrays so a field with multiple entries survives a read and
                // edit.
                if (properties.contains(field)) {
                    NSMutableArray* values = [NSMutableArray array];
                    for (const auto& item : properties.value(field)) {
                        if (NSString* word = native(item)) [values addObject:word];
                    }
                    if (values.count) text[key] = values;
                }
            }
            NSMutableDictionary* result = [@{@"text":text} mutableCopy];
            if (file.complexPropertyKeys().contains("PICTURE")) {
                const auto pictures = file.complexProperties("PICTURE");
                const auto found = std::find_if(pictures.begin(), pictures.end(), isFront);
                if (found != pictures.end()) {
                    const auto data = found->value("data").toByteVector();
                    result[@"artwork"] = [NSData dataWithBytes:data.data() length:data.size()];
                    result[@"mime"] = native(found->value("mimeType").toString()) ?: @"";
                }
            }
            NSData* binary = [NSPropertyListSerialization dataWithPropertyList:result format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            return (__bridge_retained void*)binary;
        } catch (...) { return nullptr; }
    }
}

extern "C" __attribute__((visibility("default"))) int audio_tags_write(const char* path, const void* bytes, size_t count) {
    @autoreleasepool {
        try {
            NSData* binary = [NSData dataWithBytesNoCopy:const_cast<void*>(bytes) length:count freeWhenDone:NO];
            NSDictionary* patch = [NSPropertyListSerialization propertyListWithData:binary options:0 format:nil error:nil];
            if (![patch isKindOfClass:NSDictionary.class]) return 1;
            TagLib::FileRef file(path, false);
            if (file.isNull() || !file.file()->isValid()) return 2;
            NSDictionary* fieldsToChange = patch[@"text"];
            if (fieldsToChange.count) {
                auto properties = file.properties();
                for (NSString* key in fieldsToChange) {
                    if (![fields() containsObject:key]) return 3;
                    TagLib::String field(key.UTF8String);
                    TagLib::StringList values;
                    for (NSString* item in fieldsToChange[key]) values.append(TagLib::String(item.UTF8String, TagLib::String::UTF8));
                    if (values.isEmpty()) properties.erase(field);
                    else properties.replace(field, values);
                }
                const auto rejected = file.setProperties(properties);
                for (NSString* key in fieldsToChange) if (rejected.contains(key.UTF8String)) return 3;
            }
            if ([patch[@"changeArtwork"] boolValue]) {
                const auto original = file.complexProperties("PICTURE");
                TagLib::List<TagLib::VariantMap> pictures;
                bool skipped = false;
                for (const auto& picture : original) {
                    if (!skipped && isFront(picture)) { skipped = true; continue; }
                    pictures.append(picture);
                }
                NSData* image = patch[@"artwork"];
                if (image.length) {
                    if (image.length > UINT32_MAX) return 4;
                    TagLib::VariantMap front;
                    front.insert("pictureType", "Front Cover");
                    front.insert("mimeType", TagLib::String([patch[@"mime"] UTF8String], TagLib::String::UTF8));
                    front.insert("data", TagLib::ByteVector((const char*)image.bytes, (unsigned int)image.length));
                    pictures.prepend(front);
                }
                if (!file.setComplexProperties("PICTURE", pictures)) return 4;
            }
            return file.save() ? 0 : 5;
        } catch (...) { return 5; }
    }
}

extern "C" __attribute__((visibility("default"))) int audio_tags_remove_artwork(const char* path) {
    @autoreleasepool {
        try {
            TagLib::FileRef file(path, false);
            if (file.isNull() || !file.file()->isValid()) return 1;
            if (file.complexProperties("PICTURE").isEmpty()) return 0;
            return file.setComplexProperties("PICTURE", {}) && file.save() ? 0 : 2;
        } catch (...) { return 2; }
    }
}

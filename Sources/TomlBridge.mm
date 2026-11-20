#import <Foundation/Foundation.h>
#include "TomlBridge.h"
#include "../Vendor/tomlplusplus/toml.hpp"

static NSString *string(std::string_view s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
}
static NSArray *lines(const toml::key& key, const toml::node& value) {
    return @[@(key.source().begin.line - 1), @(value.source().end.line)];
}

char *relay_inspect_toml(const char *input) {
    @autoreleasepool {
        NSDictionary *result;
        try {
            auto root = toml::parse(input);
            NSArray *source = [[NSString stringWithUTF8String:input] componentsSeparatedByString:@"\n"];
            NSMutableDictionary *values = [NSMutableDictionary dictionary];
            NSMutableDictionary *ranges = [NSMutableDictionary dictionary];
            NSMutableDictionary *blocks = [NSMutableDictionary dictionary];
            for (auto&& [key, value] : root) {
                if (auto s = value.value<std::string>()) {
                    NSString *k = string(key.str());
                    values[k] = string(*s);
                    ranges[k] = lines(key, value);
                }
            }
            if (auto providers = root["model_providers"].as_table()) {
                for (auto&& [key, value] : *providers) {
                    NSString *id = string(key.str());
                    if (![id hasPrefix:@"relay_switch_"]) continue;
                    auto t = value.as_table();
                    // Only replace sections with our exact header and known shape. External
                    // additions remain in place and a collision is reported to the caller.
                    blocks[id] = @[];
                    if (!t || t->size() != 4 || !(*t)["name"].is_string() ||
                        !(*t)["base_url"].is_string() || !(*t)["wire_api"].is_string() ||
                        !(*t)["auth"].as_table() || !(*t)["auth"].as_table()->is_inline()) continue;
                    auto header = t->source().begin.line - 1;
                    if (header >= source.count ||
                        ![[source[header] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqual:[NSString stringWithFormat:@"[model_providers.%@]",id]]) continue;
                    NSMutableArray *spans = [NSMutableArray arrayWithObject:@[@(header), @(header+1)]];
                    for (auto&& [k, v] : *t) [spans addObject:lines(k,v)];
                    blocks[id] = spans;
                }
            }
            result = @{@"values":values, @"ranges":ranges, @"blocks":blocks};
        } catch (const toml::parse_error& e) {
            result = @{@"error":[NSString stringWithFormat:@"Codex 配置第 %u 行的 TOML 格式有误。", (unsigned)e.source().begin.line]};
        } catch (...) {
            result = @{@"error":@"无法解析 Codex 配置。"};
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        return strdup(json.UTF8String);
    }
}

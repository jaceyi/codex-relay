#pragma once
#ifdef __cplusplus
extern "C" {
#endif
// Result is a malloc-allocated UTF-8 JSON document. The caller releases it with free().
char *relay_inspect_toml(const char *input);
#ifdef __cplusplus
}
#endif

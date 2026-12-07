// SPDX-License-Identifier: GPL-3.0-or-later
// Y700 Device Spoof - 极简 Zygisk API v4 纯 Java Build 机型伪装模块
//
// 上游思路致谢：
//   - Seyud/device_faker (GPL-3.0): 参考其 v1.4.0 lite 纯 Java android.os.Build 覆写与 Companion 读配置思路
//   - topjohnwu/zygisk-module-sample (MIT): zygisk.hpp 官方 Zygisk API v4 公共头文件
//
// 本文件为独立 C++ 实现，仅覆写目标进程的 Java android.os.Build 字段后立即 dlclose，
// 不修改底层 Native 系统属性，以保留平板高分辨率识别能力。

#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include "zygisk.hpp"

namespace {

constexpr char kPackage[] = "com.tencent.tmgp.pubgmhd";
constexpr char kConfigPath[] = "/data/adb/y700_device_spoof/spoof.env";
constexpr uint32_t kMagic = 0x59445350;  // "YDSP"
constexpr size_t kValueSize = 52;
constexpr size_t kMaxValueLength = 48;

struct SpoofConfig {
    uint32_t magic;
    uint8_t enabled;
    uint8_t full_fields;
    uint8_t reserved[2];
    char manufacturer[kValueSize];
    char brand[kValueSize];
    char model[kValueSize];
    char device[kValueSize];
    char product[kValueSize];
};

static_assert(sizeof(SpoofConfig) == 268);

struct BuildField {
    const char* config_key;
    const char* field;
    const char* attestation_field;
    char (SpoofConfig::*value)[kValueSize];
    bool extended;
};

constexpr BuildField kFields[] = {
    {"MANUFACTURER", "MANUFACTURER", "MANUFACTURER_FOR_ATTESTATION", &SpoofConfig::manufacturer, false},
    {"BRAND", "BRAND", "BRAND_FOR_ATTESTATION", &SpoofConfig::brand, false},
    {"MODEL", "MODEL", "MODEL_FOR_ATTESTATION", &SpoofConfig::model, false},
    {"DEVICE", "DEVICE", "DEVICE_FOR_ATTESTATION", &SpoofConfig::device, true},
    {"PRODUCT", "PRODUCT", "PRODUCT_FOR_ATTESTATION", &SpoofConfig::product, true},
};

void copy_value(char (&target)[kValueSize], const char* value) {
    target[0] = '\0';
    const size_t length = std::strlen(value);
    if (length == 0 || length > kMaxValueLength) return;
    for (size_t i = 0; i < length; ++i) {
        const char c = value[i];
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
              c == '_' || c == '.' || c == ' ' || c == '-' ||
              c == ',' || c == '+' || c == '(' || c == ')')) return;
    }
    std::memcpy(target, value, length + 1);
}

void load_config(SpoofConfig& config) {
    const int fd = open(kConfigPath, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return;
    FILE* file = fdopen(fd, "r");
    if (!file) {
        close(fd);
        return;
    }

    char line[192];
    while (std::fgets(line, sizeof(line), file)) {
        if (!std::strchr(line, '\n') && !std::feof(file)) {
            int c;
            do { c = std::fgetc(file); } while (c != EOF && c != '\n');
            continue;
        }
        line[std::strcspn(line, "\r\n")] = '\0';
        char* value = std::strchr(line, '=');
        if (!value) continue;
        *value++ = '\0';
        if (std::strcmp(line, "ENABLED") == 0) {
            config.enabled = std::strcmp(value, "1") == 0;
        } else if (std::strcmp(line, "FULL_FIELDS") == 0) {
            config.full_fields = std::strcmp(value, "1") == 0;
        } else {
            for (const auto& field : kFields) {
                if (std::strcmp(line, field.config_key) == 0) {
                    copy_value(config.*(field.value), value);
                    break;
                }
            }
        }
    }
    if (std::ferror(file)) config.enabled = 0;
    std::fclose(file);
}

void companion_handler(int fd) {
    SpoofConfig config{};
    config.magic = kMagic;
    load_config(config);

    const auto* data = reinterpret_cast<const uint8_t*>(&config);
    size_t remaining = sizeof(config);
    while (remaining) {
        const ssize_t count = send(fd, data, remaining, MSG_NOSIGNAL);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        data += count;
        remaining -= static_cast<size_t>(count);
    }
    close(fd);
}

bool read_config(int fd, SpoofConfig& config) {
    const timeval timeout{1, 0};
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) != 0) return false;
    auto* data = reinterpret_cast<uint8_t*>(&config);
    size_t remaining = sizeof(config);
    while (remaining) {
        const ssize_t count = read(fd, data, remaining);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return false;
        data += count;
        remaining -= static_cast<size_t>(count);
    }
    if (config.magic != kMagic || config.enabled != 1 || config.full_fields > 1) return false;
    for (const auto& field : kFields) (config.*(field.value))[kValueSize - 1] = '\0';
    return true;
}

bool is_target(JNIEnv* env, const zygisk::AppSpecializeArgs& args) {
    if (args.app_data_dir) {
        const char* dir = env->GetStringUTFChars(args.app_data_dir, nullptr);
        if (!dir) {
            env->ExceptionClear();
            return false;
        }
        const char* slash = std::strrchr(dir, '/');
        const bool has_dir = *dir != '\0';
        const bool target = std::strcmp(slash ? slash + 1 : dir, kPackage) == 0;
        env->ReleaseStringUTFChars(args.app_data_dir, dir);
        if (has_dir) return target;
    }
    if (!args.nice_name) return false;
    const char* name = env->GetStringUTFChars(args.nice_name, nullptr);
    if (!name) {
        env->ExceptionClear();
        return false;
    }
    constexpr size_t length = sizeof(kPackage) - 1;
    const bool target = std::strncmp(name, kPackage, length) == 0 &&
        (name[length] == '\0' || (name[length] == ':' && name[length + 1] != '\0'));
    env->ReleaseStringUTFChars(args.nice_name, name);
    return target;
}

void set_field(JNIEnv* env, jclass build, const char* name, jstring value) {
    const jfieldID id = env->GetStaticFieldID(build, name, "Ljava/lang/String;");
    if (!id) {
        env->ExceptionClear();
        return;
    }
    env->SetStaticObjectField(build, id, value);
    if (env->ExceptionCheck()) env->ExceptionClear();
}

void set_build(JNIEnv* env, const SpoofConfig& config) {
    jclass build = env->FindClass("android/os/Build");
    if (!build) {
        env->ExceptionClear();
        return;
    }
    for (const auto& field : kFields) {
        const char* value = config.*(field.value);
        if (!*value || (field.extended && !config.full_fields)) continue;
        jstring java_value = env->NewStringUTF(value);
        if (!java_value) {
            env->ExceptionClear();
            continue;
        }
        set_field(env, build, field.field, java_value);
        set_field(env, build, field.attestation_field, java_value);
        env->DeleteLocalRef(java_value);
    }
    env->DeleteLocalRef(build);
}

class DeviceSpoofModule final : public zygisk::ModuleBase {
public:
    void onLoad(zygisk::Api* api, JNIEnv* env) override {
        api_ = api;
        env_ = env;
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs* args) override {
        if (!is_target(env_, *args)) {
            api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
            return;
        }
        const int fd = api_->connectCompanion();
        if (fd < 0) return;
        SpoofConfig config{};
        const bool ready = read_config(fd, config);
        close(fd);
        if (ready) set_build(env_, config);
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs*) override {
        api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
    }

    void preServerSpecialize(zygisk::ServerSpecializeArgs*) override {
        api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
    }

private:
    zygisk::Api* api_ = nullptr;
    JNIEnv* env_ = nullptr;
};

}  // 匿名命名空间

REGISTER_ZYGISK_MODULE(DeviceSpoofModule)
REGISTER_ZYGISK_COMPANION(companion_handler)

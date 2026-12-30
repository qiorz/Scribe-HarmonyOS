#pragma once
#include <string>
#include <vector>
#include <cstdint>
namespace scribe {
std::string fingerprint(int fd);
std::string install(const std::string& root,int fd,int64_t offset,int64_t length);
std::vector<std::string> models(const std::string& root);
}

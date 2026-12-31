#pragma once
#include <cstdlib>
#include <fstream>
#include <stdexcept>
#include <string>
#include <sys/stat.h>
namespace security {
inline bool testing = false;
inline std::string path(const char* name) {
    const char* dir = std::getenv("PANPAN_SECURITY");
    if (!dir || !*dir) throw std::runtime_error("PANPAN_SECURITY missing");
    return std::string(dir) + "/" + name;
}
inline std::string secret(const char* name) {
    auto file = path(name);
    struct stat st{};
    if (stat(file.c_str(), &st) || !S_ISREG(st.st_mode) || (st.st_mode & 077))
        throw std::runtime_error("Missing or insecure key file");
    std::ifstream in(file);
    std::string value;
    if (!(in >> value) || value.size()!=64 ||
        value.find_first_not_of("0123456789abcdef")!=std::string::npos)
        throw std::runtime_error("Invalid key file");
    return value;
}
}

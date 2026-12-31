#pragma once
#include <sqlite3.h>
#include <string>
#include <json/json.h>

namespace relay {
void initRecovery(sqlite3*);
std::string issueSession(sqlite3*, const std::string& uid);
std::string resumeSession(sqlite3*, const std::string& token);
void revokeSession(sqlite3*, const std::string& uid, const std::string& token);

// Scope each operation to an authenticated sender and a stable client nonce.
// Savepoints also work inside the existing batch-send transaction.
class Delivery {
    sqlite3* db;
    std::string uid, nonce, op;
    bool active=false;
public:
    Delivery(sqlite3*,const std::string&,const Json::Value&);
    ~Delivery();
    Delivery(const Delivery&)=delete;
    Delivery& operator=(const Delivery&)=delete;
    bool duplicate(Json::Value& result);
    void commit(const Json::Value& result);
};
}

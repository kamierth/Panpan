#include "recovery.h"
#include <openssl/rand.h>
#include <openssl/sha.h>
#include <stdexcept>

namespace relay {
namespace {
void exec(sqlite3* db,const char* sql) {
    if(sqlite3_exec(db,sql,nullptr,nullptr,nullptr)!=SQLITE_OK)
        throw std::runtime_error("recovery storage error");
}
class Query {
    sqlite3_stmt* stmt=nullptr;
public:
    Query(sqlite3* db,const char* sql,std::initializer_list<std::string> args) {
        if(sqlite3_prepare_v2(db,sql,-1,&stmt,nullptr)!=SQLITE_OK)
            throw std::runtime_error("recovery statement error");
        int i=1;
        for(const auto& v:args)
            if(sqlite3_bind_text(stmt,i++,v.data(),v.size(),SQLITE_TRANSIENT)!=SQLITE_OK){
                sqlite3_finalize(stmt);
                throw std::runtime_error("recovery binding error");
            }
    }
    ~Query(){sqlite3_finalize(stmt);}
    bool run(){
        int rc=sqlite3_step(stmt);
        if(rc!=SQLITE_DONE && rc!=SQLITE_ROW)throw std::runtime_error("recovery query failed");
        return rc==SQLITE_ROW;
    }
    std::string text(int col){return reinterpret_cast<const char*>(sqlite3_column_text(stmt,col));}
};
std::string hex(const unsigned char* bytes,size_t size){
    static constexpr char digits[]="0123456789abcdef";
    std::string s;
    for(size_t i=0;i<size;++i){s+=digits[bytes[i]>>4];s+=digits[bytes[i]&15];}
    return s;
}
std::string digest(const std::string& token){
    if(token.size()!=64)throw std::invalid_argument("登录已失效，请重新登录");
    unsigned char hash[SHA256_DIGEST_LENGTH];
    if(!SHA256(reinterpret_cast<const unsigned char*>(token.data()),token.size(),hash))
        throw std::runtime_error("session digest failed");
    return hex(hash,sizeof hash);
}
}
void initRecovery(sqlite3* db){
    exec(db,"CREATE TABLE IF NOT EXISTS resume_tokens(hash TEXT PRIMARY KEY,uid INTEGER NOT NULL,expires INTEGER NOT NULL);"
            "CREATE TABLE IF NOT EXISTS delivery_receipts(uid INTEGER,nonce TEXT,op TEXT,mid INTEGER,created INTEGER,"
            "PRIMARY KEY(uid,nonce));"
            "DELETE FROM resume_tokens WHERE expires<=unixepoch();"
            "DELETE FROM delivery_receipts WHERE created<unixepoch()-604800;");
}
std::string issueSession(sqlite3* db,const std::string& uid){
    unsigned char bytes[32];
    if(RAND_bytes(bytes,sizeof bytes)!=1)throw std::runtime_error("session generation failed");
    auto token=hex(bytes,sizeof bytes);
    Query(db,"INSERT INTO resume_tokens VALUES(?,?,unixepoch()+86400)",{digest(token),uid}).run();
    return token;
}
std::string resumeSession(sqlite3* db,const std::string& token){
    Query q(db,"SELECT uid FROM resume_tokens WHERE hash=? AND expires>unixepoch()",{digest(token)});
    if(!q.run()) throw std::invalid_argument("登录已失效，请重新登录");
    return q.text(0);
}
void revokeSession(sqlite3* db,const std::string& uid,const std::string& token){
    Query(db,"DELETE FROM resume_tokens WHERE hash=? AND uid=?",{digest(token),uid}).run();
}
Delivery::Delivery(sqlite3* database,const std::string& user,const Json::Value& req)
    :db(database),uid(user),op(req["op"].asString()){
    if(op!="send" && op!="askBot" && op!="finishFile")return;
    nonce=req.get("clientNonce","").asString();
    if(nonce.empty())return;
    if(nonce.size()>100)throw std::invalid_argument("无效的发送编号");
    exec(db,"SAVEPOINT sending");
    active=true;
}
Delivery::~Delivery(){
    if(active)sqlite3_exec(db,"ROLLBACK TO sending;RELEASE sending",nullptr,nullptr,nullptr);
}
bool Delivery::duplicate(Json::Value& result){
    if(!active)return false;
    Query q(db,"SELECT op,mid FROM delivery_receipts WHERE uid=? AND nonce=?",{uid,nonce});
    if(!q.run())return false;
    if(q.text(0)!=op)throw std::invalid_argument("发送编号重复");
    result["duplicate"]=true;
    result["mid"]=q.text(1);
    if(op=="finishFile"){
        Query file(db,"SELECT fid FROM files WHERE mid=? AND state=1",{q.text(1)});
        if(!file.run())throw std::invalid_argument("文件已不可用");
        result["fid"]=file.text(0);
    }
    return true;
}
void Delivery::commit(const Json::Value& result){
    if(!active)return;
    Query(db,"INSERT INTO delivery_receipts VALUES(?,?,?,?,unixepoch())",
          {uid,nonce,op,result["message"]["mid"].asString()}).run();
    exec(db,"RELEASE sending");
    active=false;
}
}

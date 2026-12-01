#include "CurlBridge.h"
#include <curl/curl.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>
#include <CommonCrypto/CommonKeyDerivation.h>
int xc_backup_key(const void *password,size_t password_length,const unsigned char *salt,size_t salt_length,unsigned int rounds,unsigned char *key) {
    return CCKeyDerivationPBKDF(kCCPBKDF2,password,password_length,salt,salt_length,kCCPRFHmacAlgSHA256,rounds,key,32);
}
struct XCCancel {_Atomic int cancelled;};
typedef struct {unsigned char *bytes;size_t count,limit;} Buffer;
typedef struct {long header_bytes;long data_bytes;} XCSendTracker;
static pthread_once_t once=PTHREAD_ONCE_INIT;
static void initialize(void) {curl_global_init(CURL_GLOBAL_DEFAULT);}
XCCancel *xc_cancel_create(void) {return calloc(1,sizeof(XCCancel));}
void xc_cancel_set(XCCancel *token) {if(token)atomic_store(&token->cancelled,1);}
void xc_cancel_free(XCCancel *token) {free(token);}
static size_t append(char *data,size_t size,size_t count,void *opaque) {
    Buffer *buffer=opaque;
    if(size && count>SIZE_MAX/size)return 0;
    size_t length=size*count;
    if(length>buffer->limit-buffer->count)return 0;
    unsigned char *updated=realloc(buffer->bytes,buffer->count+length+1);
    if(!updated)return 0;
    buffer->bytes=updated;memcpy(updated+buffer->count,data,length);buffer->count+=length;updated[buffer->count]=0;
    return length;
}
static int progress(void *opaque,curl_off_t total,curl_off_t current,curl_off_t upload_total,curl_off_t upload_current) {
    (void)total;(void)current;(void)upload_total;(void)upload_current;
    XCCancel *token=opaque;return token && atomic_load(&token->cancelled);
}
static int trace_outbound(CURL *handle,curl_infotype type,char *data,size_t size,void *opaque) {
    (void)handle;
    XCSendTracker *tracker=opaque;
    if(!tracker || !data || size==0)return 0;
    long delta=size>(size_t)LONG_MAX ? LONG_MAX:(long)size;
    if(type==CURLINFO_HEADER_OUT) {
        /* Proxy CONNECT setup precedes target transmission; do not count it as sending the inner HTTP request. */
        if(size>=8 && memcmp(data,"CONNECT ",8)==0)return 0;
        if(tracker->header_bytes<=LONG_MAX-delta)tracker->header_bytes+=delta;
        else tracker->header_bytes=LONG_MAX;
    } else if(type==CURLINFO_DATA_OUT) {
        if(tracker->data_bytes<=LONG_MAX-delta)tracker->data_bytes+=delta;
        else tracker->data_bytes=LONG_MAX;
    }
    return 0;
}
XCResponse xc_http(const char *url,const char *method,const char *headers,const void *body,size_t body_length,
                   int proxy_port,const char *proxy_user,const char *proxy_password,long timeout_ms,
                   int redirects,int cookies,size_t limit,XCCancel *cancel) {
    pthread_once(&once,initialize);
    XCResponse response={0};Buffer received={NULL,0,limit},received_headers={NULL,0,65536};
    XCSendTracker tracker={0,0};
    CURL *curl=curl_easy_init();struct curl_slist *list=NULL;char *copy=NULL;
    if(!curl){response.code=CURLE_FAILED_INIT;return response;}
    if(headers && *headers) {
        copy=strdup(headers);if(!copy){response.code=CURLE_OUT_OF_MEMORY;goto finish;}
        char *save=NULL;
        for(char *line=strtok_r(copy,"\n",&save);line;line=strtok_r(NULL,"\n",&save)) {
            struct curl_slist *updated=curl_slist_append(list,line);
            if(!updated){response.code=CURLE_OUT_OF_MEMORY;goto finish;}list=updated;
        }
    }
#define SET(option,value) do {CURLcode code=curl_easy_setopt(curl,option,value);if(code){response.code=code;goto finish;}} while(0)
    SET(CURLOPT_URL,url);SET(CURLOPT_NOSIGNAL,1L);SET(CURLOPT_NETRC,(long)CURL_NETRC_IGNORED);
    SET(CURLOPT_PROTOCOLS_STR,"http,https");SET(CURLOPT_REDIR_PROTOCOLS_STR,"http,https");
    SET(CURLOPT_TIMEOUT_MS,timeout_ms);SET(CURLOPT_CONNECTTIMEOUT_MS,timeout_ms<10000 ? timeout_ms:10000L);
    SET(CURLOPT_SSL_VERIFYPEER,1L);SET(CURLOPT_SSL_VERIFYHOST,2L);
    SET(CURLOPT_FOLLOWLOCATION,redirects ? 1L:0L);SET(CURLOPT_MAXREDIRS,10L);
    SET(CURLOPT_HTTPHEADER,list);SET(CURLOPT_HEADEROPT,(long)CURLHEADER_SEPARATE);
    SET(CURLOPT_SUPPRESS_CONNECT_HEADERS,1L);SET(CURLOPT_UNRESTRICTED_AUTH,0L);
    if(cookies)SET(CURLOPT_COOKIEFILE,"");
    SET(CURLOPT_ACCEPT_ENCODING,"");
    SET(CURLOPT_WRITEFUNCTION,append);SET(CURLOPT_WRITEDATA,&received);
    SET(CURLOPT_HEADERFUNCTION,append);SET(CURLOPT_HEADERDATA,&received_headers);
    SET(CURLOPT_XFERINFOFUNCTION,progress);SET(CURLOPT_XFERINFODATA,cancel);SET(CURLOPT_NOPROGRESS,0L);
    SET(CURLOPT_VERBOSE,1L);SET(CURLOPT_DEBUGFUNCTION,trace_outbound);SET(CURLOPT_DEBUGDATA,&tracker);
    if(proxy_port>0) {
        char proxy[64];snprintf(proxy,sizeof(proxy),"http://127.0.0.1:%d",proxy_port);
        SET(CURLOPT_PROXY,proxy);SET(CURLOPT_PROXYTYPE,(long)CURLPROXY_HTTP);SET(CURLOPT_NOPROXY,"");SET(CURLOPT_HTTPPROXYTUNNEL,1L);
        if(proxy_user && *proxy_user){SET(CURLOPT_PROXYAUTH,(long)CURLAUTH_BASIC);SET(CURLOPT_PROXYUSERNAME,proxy_user);SET(CURLOPT_PROXYPASSWORD,proxy_password);}
    } else {SET(CURLOPT_PROXY,"");SET(CURLOPT_NOPROXY,"*");}
    if(strcmp(method,"HEAD")==0)SET(CURLOPT_NOBODY,1L);
    else if(strcmp(method,"POST")==0) {SET(CURLOPT_POST,1L);SET(CURLOPT_POSTFIELDS,body ? body:"");SET(CURLOPT_POSTFIELDSIZE_LARGE,(curl_off_t)body_length);}
    else {if(body_length){SET(CURLOPT_POSTFIELDS,body);SET(CURLOPT_POSTFIELDSIZE_LARGE,(curl_off_t)body_length);}SET(CURLOPT_CUSTOMREQUEST,method);}
    response.code=curl_easy_perform(curl);
    curl_easy_getinfo(curl,CURLINFO_RESPONSE_CODE,&response.status);
    curl_easy_getinfo(curl,CURLINFO_REQUEST_SIZE,&response.request_size);
    curl_off_t uploaded=0;
    curl_easy_getinfo(curl,CURLINFO_SIZE_UPLOAD_T,&uploaded);
    long tracked=(tracker.header_bytes<=LONG_MAX-tracker.data_bytes) ? (tracker.header_bytes+tracker.data_bytes):LONG_MAX;
    if(uploaded>0) {
        long up_long=uploaded>(curl_off_t)LONG_MAX ? LONG_MAX:(long)uploaded;
        if(up_long>tracked)tracked=up_long;
    }
    response.sent_size=tracked;
finish:
    response.body=received.bytes;response.body_length=received.count;response.headers=(char *)received_headers.bytes;response.headers_length=received_headers.count;
    free(copy);curl_slist_free_all(list);curl_easy_cleanup(curl);return response;
}
void xc_response_free(XCResponse *response) {free(response->body);free(response->headers);response->body=NULL;response->headers=NULL;}

#ifndef TIDEWAY_CURL_BRIDGE_H
#define TIDEWAY_CURL_BRIDGE_H
#include <stddef.h>
typedef struct XCCancel XCCancel;
typedef struct {int code;long status;long request_size;long sent_size;unsigned char *body;size_t body_length;char *headers;size_t headers_length;} XCResponse;
XCCancel *xc_cancel_create(void);
void xc_cancel_set(XCCancel *token);
void xc_cancel_free(XCCancel *token);
XCResponse xc_http(const char *url,const char *method,const char *headers,const void *body,size_t body_length,
                   int proxy_port,const char *proxy_user,const char *proxy_password,long timeout_ms,
                   int redirects,int cookies,size_t limit,XCCancel *cancel);
void xc_response_free(XCResponse *response);
int xc_backup_key(const void *password,size_t password_length,const unsigned char *salt,size_t salt_length,unsigned int rounds,unsigned char *key);
#endif

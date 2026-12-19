#ifndef SMOLCHAT_BRIDGING_H
#define SMOLCHAT_BRIDGING_H

int smolchat_main(int argc, char ** argv);
void smolchat_request_stop(void);
void * smolchat_engine_new(int argc, char ** argv, char * errbuf, int errlen);
int smolchat_engine_chat(void * eng, const char * prompt, void (*cb)(const char *, int, void *), void * cctx, char * statsbuf, int statslen);
void smolchat_engine_reset(void * eng);
void smolchat_engine_free(void * eng);

#endif

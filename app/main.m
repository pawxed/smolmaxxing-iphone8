// SmolChat for TrollStore: the smolchat chat server plus a WKWebView that shows
// the page it serves. The model is any .gguf copied into the app's Documents
// folder (visible in the Files app thanks to UIFileSharingEnabled).
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#include <stdlib.h>
#include <string.h>

extern int smolchat_main(int argc, char ** argv);

static NSString * find_model(void) {
	NSString * docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
	NSArray * files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:docs error:nil];
	for (NSString * f in files) {
		if ([[f pathExtension].lowercaseString isEqualToString:@"gguf"]) {
			return [docs stringByAppendingPathComponent:f];
		}
	}
	return nil;
}

static void run_server(NSString * model) {
	char * argv[] = {
		(char *) "smolchat", (char *) "-m", (char *) [model fileSystemRepresentation],
		(char *) "--serve", (char *) "8080",
		(char *) "--host", (char *) "127.0.0.1",
		(char *) "-t", (char *) "2",
		(char *) "-c", (char *) "1024",
		(char *) "-b", (char *) "256",
		NULL
	};
	smolchat_main(13, argv);
}

@interface ViewController : UIViewController <WKNavigationDelegate, WKUIDelegate> {
	WKWebView * _web;
	UILabel * _hint;
	int _tries;
	BOOL _loaded;
}
@end

@implementation ViewController

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = [UIColor systemBackgroundColor];

	_hint = [[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds, 24, 24)];
	_hint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_hint.numberOfLines = 0;
	_hint.textAlignment = NSTextAlignmentCenter;
	_hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
	[self.view addSubview:_hint];

	_web = [[WKWebView alloc] initWithFrame:self.view.bounds];
	_web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	_web.navigationDelegate = self;
	_web.UIDelegate = self;
	[self.view addSubview:_web];

	NSString * model = find_model();
	if (!model) {
		_web.hidden = YES;
		_hint.text = @"No model yet.\n\nCopy a .gguf file into SmolChat's folder with the Files app (On My iPhone / SmolChat), then reopen the app.";
		return;
	}
	_hint.text = @"Starting the model…";
	[NSThread detachNewThreadSelector:@selector(runServer:) toTarget:self withObject:model];
	_tries = 300;
	[self loadPage];
}

- (void)runServer:(NSString *) model {
	@autoreleasepool {
		run_server(model);
	}
}

- (void)loadPage {
	if (_loaded || _tries <= 0) {
		return;
	}
	_tries--;
	[_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:8080/"]]];
}

- (void)webView:(WKWebView *) webView didFinishNavigation:(WKNavigation *) navigation {
	_loaded = YES;
	_hint.hidden = YES;
}

- (void)webView:(WKWebView *) webView didFailProvisionalNavigation:(WKNavigation *) navigation withError:(NSError *) error {
	[self performSelector:@selector(loadPage) withObject:nil afterDelay:2.0];
}

// target=_blank links (the markdown renderer uses them) load in place.
- (WKWebView *) webView:(WKWebView *) webView createWebViewWithConfiguration:(WKWebViewConfiguration *) configuration
	forNavigationAction:(WKNavigationAction *) action windowFeatures:(WKWindowFeatures *) windowFeatures {
	if (!action.targetFrame.isMainFrame) {
		[webView loadRequest:action.request];
	}
	return nil;
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow * window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *) application didFinishLaunchingWithOptions:(NSDictionary *) launchOptions {
	[UIApplication sharedApplication].idleTimerDisabled = YES;
	self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
	self.window.rootViewController = [[ViewController alloc] init];
	[self.window makeKeyAndVisible];
	return YES;
}

@end

int main(int argc, char * argv[]) {
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}

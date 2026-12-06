/* xrc_ios.m: the game's window on iOS -- a UIWindow whose view is a CAMetalLayer-backed UIView (MoltenVK's
 * VK_EXT_metal_surface), its touches as the game's mouse, and the game's own main() started on a thread of its own
 * (a large stack, as Windows' and Android's), the process's first thread left to UIKit: UIKit takes windows, touches
 * and controller notifications only there. Built against the iOS 26 SDK and later, an app needs the UIScene
 * lifecycle (AlbaScene, the app delegate's scene configuration in Info.plist): the window is made in
 * scene:willConnectToSession:options:, which returns at once, so the main run loop runs from then on.
 * The game's files are in the app's Documents folder (FINAL FANTASY XIII-2/, cdrive/, AlbaRecomp.cfg); the first
 * launch copies the settings the app carries into Documents when they are not there. */
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "xrc_ios.h"

int xrc_game_main(int argc, char **argv); /* (xrc_rt.c, compiled with -Dmain=xrc_game_main) */
extern void SDL_SetMainReady(void); /* (SDL2, linked in: its iOS backend expects SDL_main's, ours is our own) */
extern int SDL_JoystickAttachVirtual(int type, int naxes, int nbuttons, int nhats);
extern void *SDL_JoystickOpen(int index);
extern int SDL_JoystickSetVirtualButton(void *joy, int button, unsigned char value);

static UIWindow *g_win;
static UIView *g_view;
static CAMetalLayer *g_layer;
static volatile int g_active;
static volatile int g_pw = 1280, g_ph = 720;

#define QN 512
static XrcIosEvent q[QN];
static unsigned qh, qt;
static pthread_mutex_t qm = PTHREAD_MUTEX_INITIALIZER;
static void push(int t, int a, int b, int c, int d) {
	pthread_mutex_lock(&qm);
	if (qh - qt < QN) {
		XrcIosEvent *e = &q[qh++ % QN];
		e->type = t; e->a = a; e->b = b; e->c = c; e->d = d;
	}
	pthread_mutex_unlock(&qm);
}
int xrc_ios_poll(XrcIosEvent *e) {
	int r;
	pthread_mutex_lock(&qm);
	r = qh != qt;
	if (r) *e = q[qt++ % QN];
	pthread_mutex_unlock(&qm);
	return r;
}

void xrc_ios_set_size(int w, int h) {
	if (w <= 0 || h <= 0) return;
	g_pw = w;
	g_ph = h;
	void (^set)(void) = ^{
		CAMetalLayer *l = g_layer;
		if (l && !CGSizeEqualToSize(l.drawableSize, CGSizeMake(w, h))) l.drawableSize = CGSizeMake(w, h);
	};
	if (pthread_main_np()) set();
	else dispatch_sync(dispatch_get_main_queue(), set);
}
int xrc_ios_open(int w, int h, const char *title) {
	(void)title;
	xrc_ios_set_size(w, h);
	return g_layer != nil;
}
void *xrc_ios_layer(void) { return (__bridge void *)g_layer; }
void xrc_ios_pixel_size(int *w, int *h) { *w = g_pw; *h = g_ph; }
int xrc_ios_hidden(void) { return !g_active; }

/* --------------------------------------------------------------------------------------------- the view's touches */
@interface AlbaView : UIView
@end
@implementation AlbaView
+ (Class)layerClass { return [CAMetalLayer class]; }
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)sendTouch:(UITouch *)t down:(int)d {
	CGPoint p = [t locationInView:self];
	CGPoint q2 = [t precisePreviousLocationInView:self];
	CGFloat b = self.bounds.size.width > 0 ? (CGFloat)g_pw / self.bounds.size.width : 1;
	push(XRC_IE_MOTION, (int)(p.x * b), (int)(p.y * b), (int)((p.x - q2.x) * b), (int)((p.y - q2.y) * b));
	push(XRC_IE_BUTTON, 1, d, 0, 0);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	for (UITouch *t in touches) [self sendTouch:t down:1];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	UITouch *t = [touches anyObject];
	CGPoint p = [t locationInView:self];
	CGPoint q2 = [t precisePreviousLocationInView:self];
	CGFloat b = self.bounds.size.width > 0 ? (CGFloat)g_pw / self.bounds.size.width : 1;
	push(XRC_IE_MOTION, (int)(p.x * b), (int)(p.y * b), (int)((p.x - q2.x) * b), (int)((p.y - q2.y) * b));
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	for (UITouch *t in touches) [self sendTouch:t down:0];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	for (UITouch *t in touches) [self sendTouch:t down:0];
}
@end

/* ------------------------------------------------------------------------------------- the game's files and thread */
static NSString *docs_dir(void) {
	return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}
static void set_path_env(const char *key, NSString *value) {
	if (!getenv(key)) setenv(key, [value fileSystemRepresentation], 1);
}
static void prepare_files(void) {
	NSString *docs = docs_dir();
	NSString *cfg = [docs stringByAppendingPathComponent:@"AlbaRecomp.cfg"];
	[[NSFileManager defaultManager] createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:nil];
	if (![[NSFileManager defaultManager] fileExistsAtPath:cfg]) {
		NSString *tpl = [[NSBundle mainBundle] pathForResource:@"AlbaRecomp" ofType:@"cfg"];
		if (tpl) [[NSFileManager defaultManager] copyItemAtPath:tpl toPath:cfg error:nil];
	}
	NSString *game = docs; /* (the game's files are the app's Documents: alba_data/ in it) */
	NSString *exe = [game stringByAppendingPathComponent:@"alba_data/prog/win/bin/ffxiii2img.exe"];
	set_path_env("XRC_GAME_DIR", game);
	set_path_env("XRC_EXE", exe);
	set_path_env("XRC_CDRIVE", [docs stringByAppendingPathComponent:@"cdrive"]);
	set_path_env("XRC_LOG_FILE", [docs stringByAppendingPathComponent:@"AlbaRecomp.log"]);
	chdir([docs fileSystemRepresentation]);
}
static void *game_thread(void *p) {
	char *argv[] = {(char *)"AlbaRecomp", 0};
	(void)p;
	xrc_game_main(1, argv);
	return 0;
}
static void start_game(void) {
	pthread_attr_t at;
	pthread_t t;
	pthread_attr_init(&at);
	pthread_attr_setstacksize(&at, (size_t)64 << 20); /* (the game's stack, as Windows' and Android's) */
	if (pthread_create(&t, &at, game_thread, 0) != 0) {
		fprintf(stderr, "xrc: ios: no game thread\n");
		return;
	}
	pthread_detach(t);
}

@interface AlbaScene : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation AlbaScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
	UIWindowScene *ws = (UIWindowScene *)scene;
	(void)session;
	(void)options;
	g_pw = 1280;
	g_ph = 720;
	g_win = [[UIWindow alloc] initWithWindowScene:ws];
	g_win.frame = ws.coordinateSpace.bounds;
	AlbaView *v = [[AlbaView alloc] initWithFrame:g_win.bounds];
	v.multipleTouchEnabled = NO;
	v.opaque = YES;
	v.backgroundColor = [UIColor blackColor];
	g_view = v;
	UIViewController *vc = [[UIViewController alloc] init];
	vc.view = v;
	g_win.rootViewController = vc;
	self.window = g_win;
	[g_win makeKeyAndVisible];
	[v becomeFirstResponder];
	g_layer = (CAMetalLayer *)v.layer;
	g_layer.contentsScale = [UIScreen mainScreen].nativeScale;
	g_layer.contentsGravity = kCAGravityResizeAspect;
	g_layer.framebufferOnly = YES;
	g_layer.drawableSize = CGSizeMake(g_pw, g_ph);
	g_active = 1;
	prepare_files();
	{
		int idx = SDL_JoystickAttachVirtual(1 /* SDL_JOYSTICK_TYPE_GAMECONTROLLER */, 6, 15, 0);
		fprintf(stderr, "xrc: ios: virtual pad before start %d\n", idx);
	}
	start_game();
	{ /* (a heartbeat: is the app being suspended by the system?) */
		NSString *alive = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject] stringByAppendingPathComponent:@"alive.txt"];
		[NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
			static int n;
			NSString *s2 = [NSString stringWithFormat:@"%d state=%ld\n", ++n, (long)[UIApplication sharedApplication].applicationState];
			[s2 writeToFile:alive atomically:YES encoding:NSUTF8StringEncoding error:nil];
		}];
	}
	push(XRC_IE_FOCUS, 1, 0, 0, 0); /* (the game's window: focused, as the first thing the game hears) */
	{
		/* (a one-shot Enter at 8 s: does the game wait for a key at its first screens? a test until a controller is paired) */
		static int auto_start_key;
		if (!auto_start_key) {
			auto_start_key = 1;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				int idx = SDL_JoystickAttachVirtual(1 /* SDL_JOYSTICK_TYPE_GAMECONTROLLER */, 6, 15, 0);
				fprintf(stderr, "xrc: ios: virtual pad %d\n", idx);
				if (idx >= 0) {
					void *j = SDL_JoystickOpen(idx);
					fprintf(stderr, "xrc: ios: virtual pad joy %p\n", j);
					SDL_JoystickSetVirtualButton(j, 6 /* START */, 1);
					dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
						SDL_JoystickSetVirtualButton(j, 6, 0);
					});
				}
			});
		}
	}
}
- (void)sceneWillResignActive:(UIScene *)scene { (void)scene; g_active = 0; push(XRC_IE_FOCUS, 0, 0, 0, 0); }
- (void)sceneDidBecomeActive:(UIScene *)scene { (void)scene; g_active = 1; push(XRC_IE_FOCUS, 1, 0, 0, 0); }
- (void)sceneDidEnterBackground:(UIScene *)scene { (void)scene; g_active = 0; }
- (void)sceneWillEnterForeground:(UIScene *)scene { (void)scene; g_active = 1; }
@end

@interface AlbaApp : UIResponder <UIApplicationDelegate>
@end
@implementation AlbaApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
	(void)app;
	(void)opts;
	return YES;
}
@end

int main(int argc, char *argv[]) {
	SDL_SetMainReady(); /* (SDL2's iOS check: it is not started by SDL_main, this app has its own) */
	fprintf(stderr, "xrc: ios: main\n");
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass([AlbaApp class]));
	}
}

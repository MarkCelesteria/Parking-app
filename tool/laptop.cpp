// Minimal Windows host for testing the same Flutter screens with MinGW.
// Flutter plugins requiring native registrars are unavailable in this build.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <cstdint>
#include <flutter_windows.h>

static FlutterDesktopViewControllerRef controller;
static HWND view;
static LRESULT CALLBACK WindowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
  LRESULT result = 0;
  if(controller && FlutterDesktopViewControllerHandleTopLevelWindowProc(controller,hwnd,msg,wp,lp,&result)) return result;
  switch(msg) {
    case WM_SIZE:
      if(view) MoveWindow(view,0,0,LOWORD(lp),HIWORD(lp),TRUE);
      return 0;
    case WM_SETFOCUS:
      if(view) SetFocus(view);
      return 0;
    case WM_TIMER:
      PostQuitMessage(5);
      return 0;
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(hwnd,msg,wp,lp);
}

int WINAPI WinMain(HINSTANCE inst,HINSTANCE,LPSTR args,int show) {
  const bool smoke = lstrcmpA(args,"--check-startup")==0;
  SetProcessDPIAware();
  CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
  WNDCLASSW wc{};
  wc.hInstance=inst;
  wc.lpfnWndProc=WindowProc;
  wc.hCursor=LoadCursor(NULL,IDC_ARROW);
  wc.lpszClassName=L"ParkITDesktop";
  if(!RegisterClassW(&wc)) return 1;
  auto hwnd=CreateWindowW(wc.lpszClassName,L"ParkIT",WS_OVERLAPPEDWINDOW,
     CW_USEDEFAULT,CW_USEDEFAULT,900,740,NULL,NULL,inst,NULL);
  if(!hwnd)return 2;
  FlutterDesktopEngineProperties props{};
  props.assets_path=L"data\\flutter_assets";
  props.icu_data_path=L"data\\icudtl.dat";
  props.aot_library_path=L"data\\app.so";
  auto engine=FlutterDesktopEngineCreate(&props);
  if(!engine)return 3;
  RECT area{};
  GetClientRect(hwnd,&area);
  controller=FlutterDesktopViewControllerCreate(area.right,area.bottom,engine);
  if(!controller)return 4;
  view=FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller));
  SetParent(view,hwnd);
  MoveWindow(view,0,0,area.right,area.bottom,TRUE);
  if(smoke){
    SetTimer(hwnd,1,30000,nullptr);
    FlutterDesktopEngineSetNextFrameCallback(engine,[](void* h){
      PostMessageW(static_cast<HWND>(h),WM_CLOSE,0,0);
    },hwnd);
  } else {
    ShowWindow(hwnd,show);
    SetFocus(view);
  }
  FlutterDesktopViewControllerForceRedraw(controller);
  MSG msg;
  while(GetMessageW(&msg,NULL,0,0)>0){
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  FlutterDesktopViewControllerDestroy(controller);
  CoUninitialize();
  return static_cast<int>(msg.wParam);
}

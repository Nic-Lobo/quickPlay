unit uVideoPlayer;

{ A small video player control for the media panel.

  It uses MFPlay (mfplay.dll, Media Foundation), which is part of Windows since
  Windows 7, so no extra DLL has to be shipped.  It plays what Windows itself
  can play: MP4 (H.264), WMV, AVI, MOV, MKV (Windows 10 and later) and others
  for which a Media Foundation codec is installed.  FLV is not supported.

  mfplay.dll is loaded on first use; if it's missing (Windows 'N' editions
  without the Media Feature Pack) videos are simply not shown.

  The video is letterboxed to keep its aspect ratio and loops until it is
  stopped.  It pauses while the control isn't showing (eg another media panel
  tab is selected). }

interface

uses Windows, Messages, SysUtils, Classes, Controls, Graphics, Forms, ExtCtrls;

const
  WM_JVIDEO_FAILED = WM_USER + 701;
  WM_JVIDEO_HIDDEN = WM_USER + 702;

type
  // ---- MFPlay declarations (mfplay.h) ------------------------------------

  PMFPEventHeader = ^TMFPEventHeader;
  TMFPEventHeader = record
    eEventType     : Integer;  //MFP_EVENT_TYPE
    hrEvent        : HResult;
    pMediaPlayer   : Pointer;  //IMFPMediaPlayer (not AddRef'd)
    eState         : Integer;  //MFP_MEDIAPLAYER_STATE
    pPropertyStore : Pointer;
  end;

  // the method order must match mfplay.h exactly (it's the vtable).
  IMFPMediaPlayer = interface(IUnknown)
    ['{A714590A-58AF-430a-85BF-44F5EC838D85}']
    function Play : HResult; stdcall;
    function Pause : HResult; stdcall;
    function Stop : HResult; stdcall;
    function FrameStep : HResult; stdcall;
    function SetPosition(guidPositionType : PGUID; pvPositionValue : Pointer) : HResult; stdcall;
    function GetPosition(guidPositionType : PGUID; pvPositionValue : Pointer) : HResult; stdcall;
    function GetDuration(guidPositionType : PGUID; pvDurationValue : Pointer) : HResult; stdcall;
    function SetRate(flRate : Single) : HResult; stdcall;
    function GetRate(out pflRate : Single) : HResult; stdcall;
    function GetSupportedRates(fForwardDirection : BOOL; out pflSlowestRate : Single; out pflFastestRate : Single) : HResult; stdcall;
    function GetState(out peState : Integer) : HResult; stdcall;
    function CreateMediaItemFromURL(pwszURL : PWideChar; fSync : BOOL; dwUserData : NativeUInt; ppMediaItem : Pointer) : HResult; stdcall;
    function CreateMediaItemFromObject(pIUnknownObj : Pointer; fSync : BOOL; dwUserData : NativeUInt; ppMediaItem : Pointer) : HResult; stdcall;
    function SetMediaItem(pIMFPMediaItem : Pointer) : HResult; stdcall;
    function ClearMediaItem : HResult; stdcall;
    function GetMediaItem(ppIMFPMediaItem : Pointer) : HResult; stdcall;
    function GetVolume(out pflVolume : Single) : HResult; stdcall;
    function SetVolume(flVolume : Single) : HResult; stdcall;
    function GetBalance(out pflBalance : Single) : HResult; stdcall;
    function SetBalance(flBalance : Single) : HResult; stdcall;
    function GetMute(out pfMute : BOOL) : HResult; stdcall;
    function SetMute(fMute : BOOL) : HResult; stdcall;
    function GetNativeVideoSize(pszVideo : PSize; pszARVideo : PSize) : HResult; stdcall;
    function GetIdealVideoSize(pszMin : PSize; pszMax : PSize) : HResult; stdcall;
    function SetVideoSourceRect(pnrcSource : Pointer) : HResult; stdcall;
    function GetVideoSourceRect(pnrcSource : Pointer) : HResult; stdcall;
    function SetAspectRatioMode(dwAspectRatioMode : DWORD) : HResult; stdcall;
    function GetAspectRatioMode(out pdwAspectRatioMode : DWORD) : HResult; stdcall;
    function GetVideoWindow(out phwndVideo : HWND) : HResult; stdcall;
    function UpdateVideo : HResult; stdcall;
    function SetBorderColor(Clr : COLORREF) : HResult; stdcall;
    function GetBorderColor(out pClr : COLORREF) : HResult; stdcall;
    function InsertEffect(pEffect : Pointer; fOptional : BOOL) : HResult; stdcall;
    function RemoveEffect(pEffect : Pointer) : HResult; stdcall;
    function RemoveAllEffects : HResult; stdcall;
    function Shutdown : HResult; stdcall;
  end;

  IMFPMediaPlayerCallback = interface(IUnknown)
    ['{766C8FFB-5FDB-4fea-A28D-B912996F51BD}']
    procedure OnMediaPlayerEvent(pEventHeader : PMFPEventHeader); stdcall;
  end;

  // ---- the control ------------------------------------------------------

  TJVideoPanel = class(TCustomControl)
  private
    _Player   : IMFPMediaPlayer;
    _Callback : IMFPMediaPlayerCallback;
    _CallbackObj : TObject;  //the object behind _Callback (a TJVideoCallback)
    _ItemReady : Boolean;    //the file is opened and can be played
    _Started : Boolean;      //OnStarted has been called for this video
    _Held : Boolean;         //paused by HoldVideo, don't go on by itself
    _Still : TBitmap;        //shown until the video has started (nil = colour)
    _PlayHidden : Boolean;   //play although the control isn't on screen
    _Sound    : Boolean;
    _Generation : Integer;   //counts the videos started, to ignore messages of old ones
    _OnFailed : TNotifyEvent;
    _OnStarted : TNotifyEvent;
    _OnHidden : TNotifyEvent;
    procedure WMEraseBkgnd(var Message : TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMSize(var Message : TWMSize); message WM_SIZE;
    procedure WMVideoFailed(var Message : TMessage); message WM_JVIDEO_FAILED;
    procedure WMVideoHidden(var Message : TMessage); message WM_JVIDEO_HIDDEN;
    procedure CMShowingChanged(var Message : TMessage); message CM_SHOWINGCHANGED;
  protected
    procedure Paint; override;
    procedure DestroyWnd; override;
  public
    constructor Create(AOwner : TComponent); override;
    destructor Destroy; override;
    //starts the video (asynchronously).  Returns False if it can't even be started.
    function PlayVideo(const FileName : String; Sound : Boolean) : Boolean;
    procedure StopVideo;
    //pause the video until ResumeVideo (eg while the screenshot is faded out)
    procedure HoldVideo;
    procedure ResumeVideo;
    //a picture (eg the screenshot) shown until the video has started;
    //SetStill(nil) removes it.
    procedure SetStill(Still : TBitmap);
    //throws the window away (it's made new when the control is shown again),
    //so nothing of the previous video can be left in it.  Only while hidden.
    procedure ResetWindow;
    //may run while hidden (to start it unseen and show it once it has pictures)
    function CanRun : Boolean;
    property PlayWhileHidden : Boolean read _PlayHidden write _PlayHidden;
    //how far the video has played in ms, -1 if unknown
    function PlayedMs : Integer;
    function IsActive : Boolean;
    procedure HandlePlayerEvent(Header : PMFPEventHeader);
    //called (via a posted message) when the file can't be played.
    property OnFailed : TNotifyEvent read _OnFailed write _OnFailed;
    //called when the video has really started (the first frame is on screen).
    property OnStarted : TNotifyEvent read _OnStarted write _OnStarted;
    //called (via a posted message) when the video got out of view, eg another
    //tab was selected.
    property OnHidden : TNotifyEvent read _OnHidden write _OnHidden;
    property Color; //background and border colour around the video
    property OnClick;
  end;

  // A black, click-through window laid over an area of the screen whose
  // opacity is faded, to darken the screenshot and then bring the video up
  // from black.  A separate top-level window is used because the video
  // renderer draws straight to the screen and can't be blended otherwise.
  TJFadeForm = class(TForm)
  private
    procedure WMEraseBkgnd(var Message : TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure CreateParams(var Params : TCreateParams); override;
    procedure Paint; override;
  public
    Image : TBitmap;  //a still of what's under the window (nil = just black)
    Dark : Integer;   //0..255: how much the still is darkened
    destructor Destroy; override;
  end;

  TJFadeMode = (jfmHold, jfmAlpha, jfmDark);

  TJFadeOverlay = class(TObject)
  private
    _Form : TJFadeForm;
    _Timer : TTimer;
    _Guard : TWinControl;
    _Rect : TRect;
    _From, _To : Integer;
    _StartTick : Cardinal;
    _Duration : Cardinal;
    _OnDone : TNotifyEvent;
    _Mode : TJFadeMode;
    procedure Tick(Sender : TObject);
    procedure SetAlpha(Value : Integer);
    procedure NeedForm();
    procedure ShowAt(const ScreenRect : TRect);
  public
    constructor Create(Guard : TWinControl);
    destructor Destroy; override;
    //covers ScreenRect and fades the black from FromAlpha to ToAlpha (0 = clear,
    //255 = black), then calls OnDone.  The window is left as it is at the end.
    procedure Fade(const ScreenRect : TRect; FromAlpha, ToAlpha, DurationMs : Integer; OnDone : TNotifyEvent);
    //covers ScreenRect with a copy of Still (the screenshot as it is shown), so
    //what's below can change unseen (eg a video being opened).
    procedure ShowStill(const ScreenRect : TRect; Still : TBitmap);
    //darkens the still from FromDark to ToDark (255 = black), then calls OnDone.
    procedure Darken(FromDark, ToDark, DurationMs : Integer; OnDone : TNotifyEvent);
    procedure Hide;
  end;

//True if mfplay.dll is available, so videos can be played at all.
function VideoPlaybackAvailable : Boolean;
//True if the file has a video extension we try to play.
function IsVideoFile(const FileName : String) : Boolean;

implementation

uses ActiveX;

const
  //MFP_EVENT_TYPE
  MFP_EVENT_TYPE_PLAY           = 0;
  MFP_EVENT_TYPE_MEDIAITEM_SET  = 6;
  MFP_EVENT_TYPE_ERROR          = 10;
  MFP_EVENT_TYPE_PLAYBACK_ENDED = 11;

  //MFVideoAspectRatioMode
  MFVideoARMode_PreservePicture = 1;

  VT_I8 = 20;

  //MFP_POSITIONTYPE_100NS is GUID_NULL
  MFP_POSITIONTYPE_100NS : TGUID = '{00000000-0000-0000-0000-000000000000}';

  VideoExtensions : array[0..10] of String =
    ('.mp4', '.m4v', '.mov', '.wmv', '.asf', '.avi', '.mkv', '.mpg', '.mpeg', '.3gp', '.webm');

type
  //PROPVARIANT with just the member we need (a 64 bit integer).  The padding
  //makes it as big as the real one on 32 and 64 bit.
  TJPropVariant = record
    vt : Word;
    wReserved1, wReserved2, wReserved3 : Word;
    case Integer of
      0: (hVal : Int64);
      1: (pad : array[0..1] of Pointer);
  end;

  TMFPCreateMediaPlayer = function(pwszURL : PWideChar; fStartPlayback : BOOL;
    creationOptions : DWORD; pCallback : IMFPMediaPlayerCallback; hwndVideo : HWND;
    out ppMediaPlayer : IMFPMediaPlayer) : HResult; stdcall;

  //receives the player events.  MFPlay calls it on the thread that created the
  //player (the main thread), through that thread's message loop.
  TJVideoCallback = class(TInterfacedObject, IMFPMediaPlayerCallback)
  public
    Owner : TJVideoPanel; //nil once the owner has stopped the video
    procedure OnMediaPlayerEvent(pEventHeader : PMFPEventHeader); stdcall;
  end;

var
  _MFPlayLib : HMODULE = 0;
  _MFPlayTried : Boolean = False;
  _MFPCreateMediaPlayer : TMFPCreateMediaPlayer = nil;
  _ComInitDone : Boolean = False;

{-----------------------------------------------------------------------------}

function VideoPlaybackAvailable : Boolean;
begin
  if not _MFPlayTried then
  begin
    _MFPlayTried := True;
    _MFPlayLib := LoadLibrary('mfplay.dll');
    if _MFPlayLib <> 0 then
      @_MFPCreateMediaPlayer := GetProcAddress(_MFPlayLib, 'MFPCreateMediaPlayer');
  end;
  Result := Assigned(_MFPCreateMediaPlayer);
end;

{-----------------------------------------------------------------------------}

function IsVideoFile(const FileName : String) : Boolean;
var
  Ext : String;
  i : Integer;
begin
  Result := False;
  Ext := LowerCase(ExtractFileExt(FileName));
  for i := Low(VideoExtensions) to High(VideoExtensions) do
    if Ext = VideoExtensions[i] then
    begin
      Result := True;
      Exit;
    end;
end;

{-----------------------------------------------------------------------------}
{ TJVideoCallback }
{-----------------------------------------------------------------------------}

procedure TJVideoCallback.OnMediaPlayerEvent(pEventHeader : PMFPEventHeader);
begin
  if (Owner <> nil) and (pEventHeader <> nil) then
    Owner.HandlePlayerEvent(pEventHeader);
end;

{-----------------------------------------------------------------------------}
{ TJVideoPanel }
{-----------------------------------------------------------------------------}

constructor TJVideoPanel.Create(AOwner : TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  Color := clBlack;
  DoubleBuffered := False; //the video renderer draws straight into our window
end;

{-----------------------------------------------------------------------------}

destructor TJVideoPanel.Destroy;
begin
  StopVideo;
  FreeAndNil(_Still);
  inherited Destroy;
end;

{-----------------------------------------------------------------------------}

function TJVideoPanel.PlayVideo(const FileName : String; Sound : Boolean) : Boolean;
var
  Callback : TJVideoCallback;
  hr : HResult;
begin
  StopVideo;
  Result := False;
  if (FileName = '') or not FileExists(FileName) or not VideoPlaybackAvailable then
    Exit;

  if not _ComInitDone then
  begin
    //normally already done by the VCL, then this does nothing.
    CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
    _ComInitDone := True;
  end;

  _Sound := Sound;
  _ItemReady := False;
  _Started := False;
  _Held := False;
  Inc(_Generation);
  Callback := TJVideoCallback.Create;
  Callback.Owner := Self;
  _CallbackObj := Callback;
  _Callback := Callback;

  //don't start yet: mute first when the media item is set (see HandlePlayerEvent).
  hr := _MFPCreateMediaPlayer(PWideChar(FileName), False, 0, _Callback, Handle, _Player);
  if Failed(hr) or (_Player = nil) then
  begin
    Callback.Owner := nil;
    _Player := nil;
    _CallbackObj := nil;
    _Callback := nil;
    Exit;
  end;

  Result := True;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.StopVideo;
var
  Player : IMFPMediaPlayer;
begin
  _ItemReady := False;
  if _CallbackObj <> nil then
    TJVideoCallback(_CallbackObj).Owner := nil;
  _CallbackObj := nil;

  Player := _Player;
  _Player := nil;
  if Player <> nil then
  begin
    Player.Stop;
    //Shutdown releases the player's reference to the callback.
    Player.Shutdown;
    Player := nil;
  end;
  _Callback := nil;

  if HandleAllocated then
    Invalidate;
end;

{-----------------------------------------------------------------------------}

function TJVideoPanel.IsActive : Boolean;
begin
  Result := _Player <> nil;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.HandlePlayerEvent(Header : PMFPEventHeader);
var
  PosVal : TJPropVariant;
begin
  if _Player = nil then
    Exit;

  case Header.eEventType of
    MFP_EVENT_TYPE_MEDIAITEM_SET:
      begin
        if Failed(Header.hrEvent) then
        begin
          //eg an unsupported format.  Don't shut the player down inside its own callback.
          if HandleAllocated then
            PostMessage(Handle, WM_JVIDEO_FAILED, WPARAM(_Generation), 0);
          Exit;
        end;
        _ItemReady := True;
        //these only work once the file is opened.
        _Player.SetAspectRatioMode(MFVideoARMode_PreservePicture);
        _Player.SetBorderColor(ColorToRGB(Color));
        _Player.SetMute(not _Sound);
        if CanRun then
          _Player.Play;
      end;

    MFP_EVENT_TYPE_PLAYBACK_ENDED:
      begin
        //loop: back to the start and play again.
        FillChar(PosVal, SizeOf(PosVal), 0);
        PosVal.vt := VT_I8;
        PosVal.hVal := 0;
        //MFP_POSITIONTYPE_100NS should be GUID_NULL; if the seek is refused,
        //Stop also puts the position back to the start.
        if Failed(_Player.SetPosition(@MFP_POSITIONTYPE_100NS, @PosVal)) then
          _Player.Stop;
        if CanRun and not _Held then
          _Player.Play;
      end;

    MFP_EVENT_TYPE_ERROR:
      if HandleAllocated then
        PostMessage(Handle, WM_JVIDEO_FAILED, WPARAM(_Generation), 0);

    MFP_EVENT_TYPE_PLAY:
      if Failed(Header.hrEvent) then
      begin
        if _ItemReady and HandleAllocated then
          PostMessage(Handle, WM_JVIDEO_FAILED, WPARAM(_Generation), 0);
      end
      else if not _Started then
      begin
        _Started := True;
        if Assigned(_OnStarted) then
          _OnStarted(Self);
      end;
  end;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.WMVideoFailed(var Message : TMessage);
begin
  if (_Player = nil) or (Integer(Message.WParam) <> _Generation) then
    Exit; //already stopped, eg the next game was selected meanwhile
  StopVideo;
  if Assigned(_OnFailed) then
    _OnFailed(Self);
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.Paint;
begin
  if (_Still <> nil) and not ((_Player <> nil) and _Started) then
    Canvas.Draw(0, 0, _Still) //until the video has started
  else if (_Player <> nil) and _Started then
    _Player.UpdateVideo //the renderer repaints the current frame
  else
    //no video (yet): black, like the renderer before its first picture (so
    //there's only one change, black -> video) - this also wipes out the last
    //picture of the previous video, which the window would otherwise still show
  begin
    Canvas.Brush.Color := clBlack;
    Canvas.FillRect(ClientRect);
  end;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.WMEraseBkgnd(var Message : TWMEraseBkgnd);
begin
  //no background erase, it makes the video flicker.  Paint fills when there's no video.
  Message.Result := 1;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.WMSize(var Message : TWMSize);
begin
  inherited;
  if _Player <> nil then
    _Player.UpdateVideo;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.CMShowingChanged(var Message : TMessage);
begin
  inherited;
  //pause while hidden (eg another media panel tab is selected), go on when shown again.
  if (_Player <> nil) and _ItemReady then
  begin
    if CanRun and not _Held then
      _Player.Play
    else if not CanRun then
      _Player.Pause;
  end;
  //out of view: tell the owner (posted, not while the showing state changes)
  if (_Player <> nil) and not CanRun and HandleAllocated then
    PostMessage(Handle, WM_JVIDEO_HIDDEN, WPARAM(_Generation), 0);
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.WMVideoHidden(var Message : TMessage);
begin
  //still the same video and still out of view?
  if (_Player = nil) or (Integer(Message.WParam) <> _Generation) or CanRun then
    Exit;
  if Assigned(_OnHidden) then
    _OnHidden(Self);
end;

{-----------------------------------------------------------------------------}

function TJVideoPanel.PlayedMs : Integer;
var
  PosVal : TJPropVariant;
begin
  Result := -1;
  if (_Player = nil) or not _ItemReady then
    Exit;
  FillChar(PosVal, SizeOf(PosVal), 0);
  if Succeeded(_Player.GetPosition(@MFP_POSITIONTYPE_100NS, @PosVal)) and (PosVal.vt = VT_I8) then
    Result := Integer(PosVal.hVal div 10000); //100 ns units -> ms
end;

{-----------------------------------------------------------------------------}

function TJVideoPanel.CanRun : Boolean;
begin
  Result := Showing or _PlayHidden;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.ResetWindow;
begin
  if Visible or not HandleAllocated then
    Exit;
  StopVideo;
  DestroyHandle;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.SetStill(Still : TBitmap);
begin
  if Still = nil then
    FreeAndNil(_Still)
  else
  begin
    if _Still = nil then
      _Still := TBitmap.Create;
    _Still.Assign(Still);
  end;
  if HandleAllocated then
    Invalidate;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.HoldVideo;
begin
  _Held := True;
  if (_Player <> nil) and _ItemReady then
    _Player.Pause;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.ResumeVideo;
begin
  _Held := False;
  if (_Player <> nil) and _ItemReady and CanRun then
    _Player.Play;
end;

{-----------------------------------------------------------------------------}

procedure TJVideoPanel.DestroyWnd;
begin
  //the player is bound to our window handle, it can't survive a new one.
  StopVideo;
  inherited DestroyWnd;
end;

{-----------------------------------------------------------------------------}

{-----------------------------------------------------------------------------}
{ TJFadeForm / TJFadeOverlay }
{-----------------------------------------------------------------------------}

procedure TJFadeForm.CreateParams(var Params : TCreateParams);
begin
  inherited CreateParams(Params);
  Params.Style := WS_POPUP;
  //layered for the opacity, transparent so clicks go through, never activated.
  Params.ExStyle := WS_EX_LAYERED or WS_EX_TRANSPARENT or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW;
  //owned by the main window, so it stays on top of it (but not of other programs).
  if (Application.MainForm <> nil) and Application.MainForm.HandleAllocated then
    Params.WndParent := Application.MainForm.Handle
  else
    Params.WndParent := Application.Handle;
end;

{-----------------------------------------------------------------------------}

destructor TJFadeForm.Destroy;
begin
  FreeAndNil(Image);
  inherited Destroy;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeForm.WMEraseBkgnd(var Message : TWMEraseBkgnd);
begin
  Message.Result := 1; //Paint covers everything, no flicker
end;

{-----------------------------------------------------------------------------}

procedure TJFadeForm.Paint;
var
  Buf, Black : TBitmap;
  BF : TBlendFunction;
begin
  if (Image = nil) or (Dark >= 255) then
  begin
    Canvas.Brush.Color := clBlack;
    Canvas.FillRect(ClientRect);
    Exit;
  end;

  //the still, with black blended over it; put together off screen
  Buf := TBitmap.Create;
  try
    Buf.SetSize(ClientWidth, ClientHeight);
    Buf.Canvas.Brush.Color := clBlack;
    Buf.Canvas.FillRect(Rect(0, 0, Buf.Width, Buf.Height));
    Buf.Canvas.Draw(0, 0, Image);
    if Dark > 0 then
    begin
      Black := TBitmap.Create;
      try
        Black.SetSize(1, 1);
        Black.Canvas.Pixels[0, 0] := clBlack;
        BF.BlendOp := AC_SRC_OVER;
        BF.BlendFlags := 0;
        BF.SourceConstantAlpha := Byte(Dark);
        BF.AlphaFormat := 0;
        Windows.AlphaBlend(Buf.Canvas.Handle, 0, 0, Buf.Width, Buf.Height,
          Black.Canvas.Handle, 0, 0, 1, 1, BF);
      finally
        FreeAndNil(Black);
      end;
    end;
    Canvas.Draw(0, 0, Buf);
  finally
    FreeAndNil(Buf);
  end;
end;

{-----------------------------------------------------------------------------}

constructor TJFadeOverlay.Create(Guard : TWinControl);
begin
  inherited Create;
  _Guard := Guard;
  _Timer := TTimer.Create(nil);
  _Timer.Enabled := False;
  _Timer.Interval := 15;
  _Timer.OnTimer := Tick;
end;

{-----------------------------------------------------------------------------}

destructor TJFadeOverlay.Destroy;
begin
  FreeAndNil(_Timer);
  FreeAndNil(_Form);
  inherited Destroy;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.SetAlpha(Value : Integer);
begin
  if Value < 0 then Value := 0;
  if Value > 255 then Value := 255;
  SetLayeredWindowAttributes(_Form.Handle, 0, Byte(Value), LWA_ALPHA);
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.NeedForm();
begin
  if _Form = nil then
  begin
    _Form := TJFadeForm.CreateNew(nil);
    _Form.BorderStyle := bsNone;
    _Form.Color := clBlack;
  end;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.ShowAt(const ScreenRect : TRect);
begin
  _Rect := ScreenRect;
  SetWindowPos(_Form.Handle, HWND_TOP, _Rect.Left, _Rect.Top,
    _Rect.Right - _Rect.Left, _Rect.Bottom - _Rect.Top,
    SWP_NOACTIVATE or SWP_SHOWWINDOW);
  _Form.Repaint;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.Fade(const ScreenRect : TRect; FromAlpha, ToAlpha, DurationMs : Integer; OnDone : TNotifyEvent);
begin
  NeedForm();
  _Mode := jfmAlpha;
  _From := FromAlpha;
  _To := ToAlpha;
  _Duration := DurationMs;
  if _Duration = 0 then
    _Duration := 1;
  _OnDone := OnDone;
  _StartTick := GetTickCount;

  SetAlpha(_From);
  ShowAt(ScreenRect);
  _Timer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.ShowStill(const ScreenRect : TRect; Still : TBitmap);
begin
  NeedForm();
  if _Form.Image = nil then
    _Form.Image := TBitmap.Create;
  _Form.Image.Assign(Still);
  _Form.Dark := 0;

  //no end: the timer only checks that the area is still on screen
  _Mode := jfmHold;
  _OnDone := nil;
  //show it invisible and paint the still first, then make it opaque - so
  //there's no moment where the empty (black) window is seen
  SetAlpha(0);
  ShowAt(ScreenRect);
  SetAlpha(255);
  _Timer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.Darken(FromDark, ToDark, DurationMs : Integer; OnDone : TNotifyEvent);
begin
  NeedForm();
  _Mode := jfmDark;
  _From := FromDark;
  _To := ToDark;
  _Duration := DurationMs;
  if _Duration = 0 then
    _Duration := 1;
  _OnDone := OnDone;
  _StartTick := GetTickCount;
  _Form.Dark := _From;
  _Form.Repaint;
  _Timer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.Tick(Sender : TObject);
var
  Elapsed : Int64;
  Done : TNotifyEvent;
begin
  //64 bit, so it can't overflow (eg when the tick counter wraps)
  Elapsed := Int64(GetTickCount) - Int64(_StartTick);
  if Elapsed < 0 then
    Elapsed := _Duration;
  if Elapsed > _Duration then
    Elapsed := _Duration;

  case _Mode of
    jfmAlpha:
      SetAlpha(_From + (_To - _From) * Integer(Elapsed) div Integer(_Duration));
    jfmDark:
      begin
        _Form.Dark := _From + (_To - _From) * Integer(Elapsed) div Integer(_Duration);
        _Form.Repaint;
      end;
  end;

  //the area went out of view (eg another tab or the window minimised): don't
  //leave a black box over something else.
  if (_Guard <> nil) and _Guard.HandleAllocated and not IsWindowVisible(_Guard.Handle) then
    ShowWindow(_Form.Handle, SW_HIDE);

  if (_Mode <> jfmHold) and (Elapsed >= _Duration) then
  begin
    _Timer.Enabled := False;
    Done := _OnDone;
    _OnDone := nil;
    if Assigned(Done) then
      Done(Self);
  end;
end;

{-----------------------------------------------------------------------------}

procedure TJFadeOverlay.Hide;
begin
  _Timer.Enabled := False;
  _OnDone := nil;
  if _Form <> nil then
  begin
    if _Form.HandleAllocated then
      ShowWindow(_Form.Handle, SW_HIDE);
    //next time plain black again, unless a new still is given
    FreeAndNil(_Form.Image);
    _Form.Dark := 0;
  end;
end;

{-----------------------------------------------------------------------------}

initialization

finalization
  if _MFPlayLib <> 0 then
    FreeLibrary(_MFPlayLib);

end.

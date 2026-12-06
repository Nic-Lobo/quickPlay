unit ftabImageViewer;

interface

uses
  Windows, Messages, SysUtils, Classes, Graphics, Controls, Forms,
  Dialogs, ExtCtrls, uMediaMiscTypes, GraphicEx, StdCtrls, fJWinFontForm, uVideoPlayer, axctrls {,JvGif};  //enabling .gif in GrapghicEX's GraphicConfiguration.inc instead of using VTV's Gif support makes gifs work again....

type
  //where the change from screenshot to video is
  TJVideoPhase = (vphNone,      //no video, or waiting for the delay
                  vphStarting,  //the video is being opened behind the still
                  vphWaitFrames,//it plays, wait until its pictures are on screen
                  vphFadeIn,    //the screenshot fades into the video
                  vphPlaying);

  TtabImageViewer = class(TJWinFontForm)
    imgViewer: TImage;
    PanImgControls: TPanel;
    ImgBack: TImage;
    ImgNext: TImage;
    TimerImgs: TTimer;
    lblImageCount: TLabel;
    PanImageArea: TPanel;
    SplitInfo: TSplitter;
    memoInfo: TMemo;
    procedure ImgBackClick(Sender: TObject);
    procedure ImgNextClick(Sender: TObject);
    procedure TimerImgsTimer(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormCreate(Sender: TObject);
  private
    { Private declarations }
    _CurrentIndex : Integer;
    //video shown instead of the screenshot after a delay
    _Video : TJVideoPanel;
    _VideoTimer : TTimer;
    _VideoFile : String;
    _VideoSound : Boolean;
    _SlideShowWasOn : Boolean;
    _CountCaption : String;
    _Phase : TJVideoPhase;
    _Fade : TJFadeOverlay;
    _WaitStart : Cardinal;
    procedure ChangePicture(Index : Integer);
    function VideoScreenRect() : TRect;
    procedure VideoTimerTimer(Sender : TObject);
    procedure VideoFailed(Sender : TObject);
    procedure VideoStarted(Sender : TObject);
    procedure FadeInDone(Sender : TObject);
    procedure VideoHidden(Sender : TObject);
    procedure SplitInfoMoved(Sender : TObject);
  public
    { Public declarations }
    ImageList : TStringList;
    procedure LoadImages(inFiles : TStrings; Opt : TJTabImagesOpt);
    procedure SetVideo(const FileName : String);
    procedure StopVideo();
    procedure ShowInfoText(inText : TStrings; useFont : TFont);
    procedure HideInfoText();
  end;

implementation

uses fMain, ujImages, uQPCompObj, ujFile, uSettings, uPngAlpha, pngimage;

{$R *.dfm}

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.ChangePicture(Index : Integer);
var
  Ext:string;
  ImgStream : TMemoryStream;
  graphic : TOleGraphic;//for gifs
  //Extended Graphicformats
  AExGraphicClass: TGraphicExGraphicClass;
  AExGraphic: TGraphicExGraphic;
  //Standard Graphicformats
  AGraphicClass : TGraphicClass;
  AGraphic : TGraphic;
  Png : TPngImage;
begin
  if ImageList.Names[Index] <> '' then
  begin
    //the image is inside a zip file, in the format ZIPFILE=IMAGENAME
    ImgStream := TMemoryStream.Create;
    try
      uQPCompObj.Compression.UnCompressFileToStream(ImageList.Names[Index], ImageList.ValueFromIndex[Index], ImgStream);
      ImgStream.Position := 0;
      if (ImgStream.Size > 0) and uPngAlpha.IsPngStream(ImgStream) then
      begin
        //PNG: Delphi's loader keeps the transparency (GraphicEx makes it black)
        Png := TPngImage.Create;
        try
          Png.LoadFromStream(ImgStream);
          ImgViewer.Picture.Graphic := Png;
        finally
          FreeAndNil(Png);
        end;
      end
      else if ImgStream.Size > 0 then
      begin
        AExGraphicClass := GraphicEx.FileFormatList.GraphicFromContent(ImgStream);
        if AExGraphicClass <> Nil then
        begin
          AExGraphic := AExGraphicClass.Create;
          try
            //Load Extended Graphicformats
            AExGraphic.LoadFromStream(ImgStream);
            ImgViewer.Picture.Graphic := AExGraphic;
          finally
            FreeAndNil(AExGraphic);
          end;
        end
        else
        begin
          //Check for Standard Graphicformats
          AGraphicClass := GraphicEx.FileFormatList.GraphicFromExtension(ujFile.GetVirtualFileExtension(ImageList.ValueFromIndex[Index]));
          if AGraphicClass <> Nil then
          begin
            AGraphic := AGraphicClass.Create;
            try
              //Load Standard Graphicformats
              AGraphic.LoadFromStream(ImgStream);
              ImgViewer.Picture.Graphic := AGraphic;
            finally
              FreeAndNil(AGraphic);
            end;
          end;
        end;
      end;
    finally
      FreeAndNil(ImgStream);
    end;
  end
  else
  //its a straight image, just load it from disk.
  begin;
        imgViewer.Picture.LoadFromFile(ImageList[Index]);
  end;
  lblImageCount.Caption := Format('%d of %d', [Index+1, ImageList.Count]);
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.LoadImages(inFiles : TStrings; Opt : TJTabImagesOpt);
begin
  //a new game: stop the video of the last one, SetVideo starts a new one.
  StopVideo;
  _VideoFile := '';

  //background around the image and the video (Appearance Options -> Media Panel)
  PanImageArea.ParentBackground := False;
  PanImageArea.Color := MainFrm.Settings.MediaBackColor;
  _Video.Color := MainFrm.Settings.MediaBackColor;

  ImageList.Clear;
  ImageList.Assign(inFiles);

  if ImageList.Count = 0 then
  begin
    //no images found, load the 'no images thing'
    imgViewer.Picture.LoadFromFile(MainFrm.Settings.Paths.AppDir + 'noimagefound.jpg');
    PanImgControls.Hide;
    TimerImgs.Enabled := False;
  end
  else
  begin
    //load the first image found.
    _CurrentIndex := 0;
    ChangePicture(_CurrentIndex);
    //the bar with the arrows and '1 of 3' only makes sense with more than one image.
    if Opt.ShowControlBar and (ImageList.Count > 1) then
      PanImgControls.Show
    else
      PanImgControls.Hide;

    if Opt.SlideShowEnabled then
    begin
      TimerImgs.Interval := Opt.SlideShowTimeout * 1000;
      TimerImgs.Enabled := True;
    end
    else
      TimerImgs.Enabled := False;
  end;

end;

{-----------------------------------------------------------------------------}

// shows text (eg game info from a dat file) in a memo below the images, like the
// system/folder view does.  The splitter lets the user resize it.
procedure TtabImageViewer.ShowInfoText(inText : TStrings; useFont : TFont);
begin
  //global font and background of the text fields (Appearance Options -> Media Panel)
  memoInfo.Font.Assign(MainFrm.Settings.MediaTextFont);
  memoInfo.Color := MainFrm.Settings.MediaTextBackColor;
  memoInfo.ScrollBars := ssVertical;
  memoInfo.WordWrap := True;

  if Trim(inText.Text) <> '' then
    memoInfo.Lines.Assign(inText)
  else
  begin
    memoInfo.Lines.Clear;
    memoInfo.Lines.Add('No Information Found');
  end;

  //one height for the info text in all media tabs, saved when the splitter is moved.
  if not memoInfo.Visible then
  begin
    memoInfo.Height := MediaInfoBoxHeight(MainFrm.Settings.MediaInfoHeight, ClientHeight, ClientHeight * 2 div 5);
    memoInfo.Visible := True;
    //make sure the splitter sits directly above the memo.
    SplitInfo.Top := memoInfo.Top - SplitInfo.Height;
    SplitInfo.Visible := True;
  end
  else if (MainFrm.Settings.MediaInfoHeight > 0) and (memoInfo.Height <> MainFrm.Settings.MediaInfoHeight) then
  begin
    //another tab may have changed the height meanwhile.
    memoInfo.Height := MediaInfoBoxHeight(MainFrm.Settings.MediaInfoHeight, ClientHeight, memoInfo.Height);
    SplitInfo.Top := memoInfo.Top - SplitInfo.Height;
  end;

  //always start at the top of the text.
  memoInfo.SelStart := 0;
  memoInfo.Perform(EM_SCROLLCARET, 0, 0);
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.HideInfoText();
begin
  SplitInfo.Visible := False;
  memoInfo.Visible := False;
  memoInfo.Lines.Clear;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.FormCreate(Sender: TObject);
begin
  ImageList := TStringList.Create;

  _Video := TJVideoPanel.Create(Self);
  _Video.Visible := False;
  _Video.Align := alClient;
  _Video.Parent := PanImageArea;
  _Video.OnFailed := VideoFailed;
  _Video.OnStarted := VideoStarted;
  _Video.OnHidden := VideoHidden;
  _Fade := TJFadeOverlay.Create(PanImageArea);
  _Phase := vphNone;
  _Video.OnClick := ImgNextClick; //a click on the video goes back to the screenshots

  //remember the height of the info text for all media tabs.
  SplitInfo.OnMoved := SplitInfoMoved;

  _VideoTimer := TTimer.Create(Self);
  _VideoTimer.Enabled := False;
  _VideoTimer.OnTimer := VideoTimerTimer;

  ImgBack.Picture.LoadFromFile(MainFrm.Settings.Paths.AppDir + 'back.jpg');
  ImgNext.Picture.LoadFromFile(MainFrm.Settings.Paths.AppDir + 'next.jpg');
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.FormDestroy(Sender: TObject);
begin
  if _VideoTimer <> nil then
    _VideoTimer.Enabled := False;
  if _Video <> nil then
    _Video.StopVideo;
  FreeAndNil(_Fade);
  FreeAndNil(ImageList);
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.TimerImgsTimer(Sender: TObject);
begin
  if ImageList.Count > 1 then
  begin
    //check whether moving to the next image will need to loop around in the list.
    if _CurrentIndex + 1 > ImageList.Count-1 then
      _CurrentIndex := 0
    else
      _CurrentIndex := _CurrentIndex +1;

    ChangePicture(_CurrentIndex);
  end
  else
    TimerImgs.Enabled := False;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.ImgNextClick(Sender: TObject);
begin
  //the user wants to see the screenshots: no video (any more) for this game.
  _VideoTimer.Enabled := False;
  if _Phase <> vphNone then
  begin
    StopVideo;
    Exit;
  end;

  if ImageList.Count > 1 then
  begin
    TimerImgs.Enabled := False;
    //check whether moving to the next image will need to loop around in the list.
    if _CurrentIndex + 1 > ImageList.Count-1 then
      _CurrentIndex := 0
    else
      _CurrentIndex := _CurrentIndex +1;

    ChangePicture(_CurrentIndex);
  end;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.ImgBackClick(Sender: TObject);
begin
  //the user wants to see the screenshots: no video (any more) for this game.
  _VideoTimer.Enabled := False;
  if _Phase <> vphNone then
  begin
    StopVideo;
    Exit;
  end;

    if ImageList.Count > 1 then
  begin
    TimerImgs.Enabled := False;
    //check whether moving to the next image will need to loop around in the list.
    if _CurrentIndex - 1 < 0 then
      _CurrentIndex := ImageList.Count-1
    else
      _CurrentIndex := _CurrentIndex -1;

    ChangePicture(_CurrentIndex);
  end;
end;

{-----------------------------------------------------------------------------}

// shows FileName (a video of the game) in place of the screenshot once the
// screenshot has been shown for a while.  FileName = '' means no video.
// The delay and the sound are global settings (General Options).
procedure TtabImageViewer.SetVideo(const FileName : String);
var
  DelaySeconds : Integer;
begin
  StopVideo;
  _VideoFile := FileName;
  _VideoSound := MainFrm.Settings.VideoSound;
  //videos switched off in General Options or for now with F3
  if not MainFrm.VideosActive then
    _VideoFile := '';
  if (_VideoFile = '') or not VideoPlaybackAvailable then
    Exit;

  DelaySeconds := MainFrm.Settings.VideoDelay;
  if DelaySeconds < 0 then
    DelaySeconds := 0;
  _VideoTimer.Interval := DelaySeconds * 1000 + 50;
  _VideoTimer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

// the part of the screen where the image (and the video) is shown.
function TtabImageViewer.VideoScreenRect() : TRect;
var
  Area : TControl;
  TopLeft : TPoint;
begin
  if _Video.Visible then
    Area := _Video
  else
    Area := imgViewer;
  TopLeft := PanImageArea.ClientToScreen(Point(Area.Left, Area.Top));
  Result := Rect(TopLeft.X, TopLeft.Y, TopLeft.X + Area.Width, TopLeft.Y + Area.Height);
end;

{-----------------------------------------------------------------------------}

// the delay is over (step 1): a still of the screenshot covers the area, and
// the video is opened behind it, unseen.  While the video is being opened the
// timer is used as a time limit.
procedure TtabImageViewer.VideoTimerTimer(Sender : TObject);
var
  Still : TBitmap;
  Waited : Int64;
begin
  if _Phase = vphWaitFrames then
  begin
    //the video plays behind the still: once it has really run a little (so its
    //pictures are drawn, not just a black window) the screenshot fades into
    //the running video.
    Waited := Int64(GetTickCount) - Int64(_WaitStart);
    if (_Video.PlayedMs >= 150) or (Waited < 0) or (Waited >= 750) then
    begin
      _VideoTimer.Enabled := False;
      if not PanImageArea.Showing then
      begin
        StopVideo;
        Exit;
      end;
      _Phase := vphFadeIn;
      _Fade.Fade(VideoScreenRect, 255, 0, 500, FadeInDone);
    end;
    Exit;
  end;

  if _Phase = vphStarting then
  begin
    //the video didn't start in time.
    VideoFailed(nil);
    Exit;
  end;

  //wait until this tab is actually on screen.
  if not PanImageArea.Showing then
    Exit;

  _VideoTimer.Enabled := False;
  if (_VideoFile = '') or (_Phase <> vphNone) then
    Exit;

  //the slideshow pauses during the video.
  _SlideShowWasOn := TimerImgs.Enabled;
  TimerImgs.Enabled := False;

  //the screenshot as it is on screen now (with the background around it)
  Still := TBitmap.Create;
  try
    Still.SetSize(imgViewer.Width, imgViewer.Height);
    PanImageArea.PaintTo(Still.Canvas.Handle, -imgViewer.Left, -imgViewer.Top);
    _Fade.ShowStill(VideoScreenRect, Still);
  finally
    FreeAndNil(Still);
  end;

  _Phase := vphStarting;
  _CountCaption := lblImageCount.Caption;
  lblImageCount.Caption := 'Video';
  imgViewer.Visible := False;
  _Video.Visible := True;

  if not _Video.PlayVideo(_VideoFile, _VideoSound) then
  begin
    VideoFailed(nil);
    Exit;
  end;

  //time limit for opening the file.
  _VideoTimer.Interval := 5000;
  _VideoTimer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

// step 2: the video has started.  Its first pictures may not be drawn yet,
// so let it play on (behind the still) until it has really run - see
// VideoTimerTimer - then fade the screenshot (still) into the video.
procedure TtabImageViewer.VideoStarted(Sender : TObject);
begin
  if _Phase <> vphStarting then
    Exit;
  _Phase := vphWaitFrames;
  _WaitStart := GetTickCount;
  _VideoTimer.Enabled := False;
  _VideoTimer.Interval := 50;
  _VideoTimer.Enabled := True;
end;

{-----------------------------------------------------------------------------}

// another tab was selected: stop the video (selecting this tab again shows
// the screenshot and starts the video after the delay again).
procedure TtabImageViewer.VideoHidden(Sender : TObject);
begin
  StopVideo;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.FadeInDone(Sender : TObject);
begin
  _Fade.Hide;
  if _Phase = vphFadeIn then
    _Phase := vphPlaying;
end;

{-----------------------------------------------------------------------------}

// the video can't be played (eg unsupported format): the screenshot stays.
// (Until the video runs the still covers the area, so nothing changes there.)
procedure TtabImageViewer.VideoFailed(Sender : TObject);
begin
  _VideoFile := '';
  StopVideo;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.StopVideo();
begin
  _VideoTimer.Enabled := False;
  _Video.StopVideo;
  if _Phase <> vphNone then
  begin
    if _Video.Visible then
    begin
      _Video.Visible := False;
      imgViewer.Visible := True;
      lblImageCount.Caption := _CountCaption;
    end;
    TimerImgs.Enabled := _SlideShowWasOn;
    _Phase := vphNone;
  end;
  //last: the still (if any) covers the area until the screenshot is back
  _Fade.Hide;
end;

{-----------------------------------------------------------------------------}

procedure TtabImageViewer.SplitInfoMoved(Sender : TObject);
begin
  MainFrm.Settings.MediaInfoHeight := memoInfo.Height;
end;

{-----------------------------------------------------------------------------}

end.

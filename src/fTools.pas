unit fTools;

interface

uses
  Windows, Messages, SysUtils, Variants, Classes, Graphics, Controls, Forms,
  Dialogs, StdCtrls, Mask, JvExMask, JvToolEdit, CheckLst, uTools, ComCtrls,
  fJWinFontForm;

type
  TFrmToolCfg = class(TJWinFontForm)
    TxtFileName: TJvFilenameEdit;
    lblFileName: TLabel;
    lblName: TLabel;
    TxtName: TEdit;
    BtnOK: TButton;
    BtnCancel: TButton;
    TxtHomepage: TEdit;
    lblHomepage: TLabel;
    pgToolOpt: TPageControl;
    TabOptions: TTabSheet;
    TabMedia: TTabSheet;
    lblSysImage: TLabel;
    ChkAddToolTab: TCheckBox;
    TxtToolImage: TJvFilenameEdit;
    ChkShowAddInfo: TCheckBox;
    MemoToolInfo: TMemo;
    ChkLstCompress: TCheckListBox;
    TxtVariable: TEdit;
    TxtSpecialParam: TEdit;
    lblParamVar: TLabel;
    lblCompression: TLabel;
    lblVarBlank: TLabel;
    lblVariable: TLabel;
    lblParams: TLabel;
    ChkSupportsParam: TCheckBox;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure BtnOKClick(Sender: TObject);
  private
    { Private declarations }
    _Tool : TQPTool;
    ChkReloadAfter : TCheckBox;
    CmbHotkey : TComboBox;
  public
    { Public declarations }
    Property EditTool : TQPTool read _Tool;
    procedure SetEditTool(Tool : TQPTool);
  end;

var
  FrmToolCfg: TFrmToolCfg;

implementation

uses JclStrings, uJCompression, uQPCompObj, uJFile, uQPConst, ujMiscResourceStrs, Math;

{$R *.dfm}

{-----------------------------------------------------------------------------}

procedure TFrmToolCfg.SetEditTool(Tool : TQPTool);
var
  InStrings : TStringList;
  i : Integer;
  CurExt : String;
begin
  _Tool.Assign(Tool);
  TxtName.Text := _Tool.Name;
  TxtFileName.Text := _Tool.Path;
  if (Tool.RelativePath <> '') then TxtFileName.Text := Tool.RelativePath;
  TxtHomePage.Text := _Tool.HomePage;
  ChkSupportsParam.Checked := _Tool.CmdLine;
  TxtVariable.Text := _Tool.VarName;
  TxtSpecialParam.Text := _Tool.Parameters;
  ChkReloadAfter.Checked := _Tool.ReloadAfter;
  CmbHotkey.ItemIndex := Max(0, CmbHotkey.Items.IndexOf(_Tool.Hotkey));

  ChkLstCompress.Clear;

  for i := 0 to _Tool.CompressStrings.Count-1 do
  begin
    ChkLstCompress.Items.add(trim(_Tool.CompressStrings.Names[i]));
    ChkLstCompress.Checked[i] := StrToBool(_Tool.CompressStrings.ValueFromIndex[i]);
  end;

  //now add in any new supported formats that arent in the INI file.
  InStrings := TStringList.Create;
  try
    InStrings.Text := uQPCompObj.Compression.SupportedFileExts(cmRead);
    for i := 0 to InStrings.Count-1 do
    begin
      CurExt := ujFile.GetVirtualFileExtension(InStrings[i]);
      if ChkLstCompress.Items.IndexOf(CurExt) = -1 then
        ChkLstCompress.Items.add(CurExt);
    end;
  finally
    FreeAndNil(InStrings);
  end;

  //load media settings
  ChkAddToolTab.Checked := _Tool.ShowExeTab;
  TxtToolImage.FileName := _Tool.ExeImage;
  ChkShowAddInfo.Checked := _Tool.ShowAddInfo;
  memoToolInfo.Clear;
  memoToolInfo.Lines.AddStrings(_Tool.AdditionalInfo);
end;

{-----------------------------------------------------------------------------}

procedure TFrmToolCfg.FormCreate(Sender: TObject);
var
  InStrings : TStringList;
  i : Integer;
  CurExt : String;
  Extra : Integer;
  Lbl : TLabel;
begin
  pgToolOpt.ActivePageIndex := 0;

  //option for tools that change QuickPlay's lists (created here, not in the .dfm)
  ChkSupportsParam.Width := TxtVariable.Left + 60 - ChkSupportsParam.Left;
  ChkReloadAfter := TCheckBox.Create(Self);
  ChkReloadAfter.Parent := TabOptions;
  ChkReloadAfter.Left := TxtVariable.Left + 80;
  ChkReloadAfter.Top := ChkSupportsParam.Top;
  ChkReloadAfter.Width := TxtSpecialParam.Left + TxtSpecialParam.Width - ChkReloadAfter.Left;
  ChkReloadAfter.Height := ChkSupportsParam.Height;
  ChkReloadAfter.Caption := 'Reload lists after tool ends';
  ChkReloadAfter.Hint := 'For tools that change QuickPlay''s lists (eg ROMData.dat):' + #13#10 +
    'QuickPlay waits for the tool to end and then reloads everything.';
  ChkReloadAfter.ShowHint := True;

  //the variables only used by the Tools sidebar; the dialog grows to fit them
  Extra := 9 * (lblCompression.Height div 2);
  lblParamVar.Caption := lblParamVar.Caption + #13#10#13#10 +
    'Tools sidebar only (needs ''Supports Parameters''):' + #13#10 +
    '%ROMDATA% - The selected list, relative to the data folder.' + #13#10 +
    '%ROMDATADIR% - The full path of the selected list.' + #13#10 +
    '%GAMENAME% - The name of the selected game.' + #13#10 +
    '%SYSTEM% - The system of the selected game (from its emulator).' + #13#10 +
    '%GOODMERGECOMPAT% - 1 if the list uses GoodMerge compatibility, else 0.' + #13#10 +
    '%MEDIADIR:tab% - Folder of the image the media tab ''tab'' shows first.';
  lblParamVar.Height := lblParamVar.Height + Extra;
  lblCompression.Top := lblCompression.Top + Extra;
  ChkLstCompress.Top := ChkLstCompress.Top + Extra;
  pgToolOpt.Height := pgToolOpt.Height + Extra;
  BtnOK.Top := BtnOK.Top + Extra;
  BtnCancel.Top := BtnCancel.Top + Extra;
  Self.ClientHeight := Self.ClientHeight + Extra;

  //key that starts the tool in QuickPlay
  Lbl := TLabel.Create(Self);
  Lbl.Parent := TabOptions;
  Lbl.Caption := 'Hotkey';
  Lbl.Left := ChkLstCompress.Left + ChkLstCompress.Width + 40;
  Lbl.Top := ChkLstCompress.Top + 4;
  CmbHotkey := TComboBox.Create(Self);
  CmbHotkey.Parent := TabOptions;
  CmbHotkey.Style := csDropDownList;
  CmbHotkey.Left := Lbl.Left + Lbl.Width + 12;
  CmbHotkey.Top := ChkLstCompress.Top;
  CmbHotkey.Width := 110;
  CmbHotkey.Items.Add('(none)');
  CmbHotkey.Items.Add('F11');
  CmbHotkey.Items.Add('F12');
  CmbHotkey.ItemIndex := 0;
  CmbHotkey.Hint := 'Starts this tool with this key in QuickPlay (one tool per key).';
  CmbHotkey.ShowHint := True;
  
  _Tool := TQPTool.Create;

  //now add in any new supported formats that arent in the INI file.
  InStrings := TStringList.Create;
  try
    InStrings.Text := uQPCompObj.Compression.SupportedFileExts(cmRead);
    for i := 0 to InStrings.Count-1 do
    begin
      CurExt := ujFile.GetVirtualFileExtension(InStrings[i]);
      ChkLstCompress.Items.add(CurExt);
    end;
  finally
    FreeAndNil(InStrings);
  end;
end;

{-----------------------------------------------------------------------------}

procedure TFrmToolCfg.FormDestroy(Sender: TObject);
begin
  FreeAndNil(_Tool);
end;

{-----------------------------------------------------------------------------}

procedure TFrmToolCfg.BtnOKClick(Sender: TObject);
var
  i : integer;
begin
  if TxtName.Text <> '' then
    _Tool.Name := TxtName.Text
  else
  begin
    ModalResult := MrNone;
    MessageDlg(J_ENTER_ALL_DATA, mtError, [mbOK], 0);
    TxtName.SetFocus;
    exit;
  end;

  if FileExists(TxtFileName.Text) then   //a relative path is caught by this somehow
    _Tool.Path := TxtFileName.Text;


  //if you've changed a relative path to something else, invalidate the relative path setting
  if (TxtFileName.Text <> _Tool.RelativePath) then
    _Tool.RelativePath := '';

  //if you haven't changed the relative path, keep the full path in memory
  if (_Tool.RelativePath <> '') and (TxtFileName.Text = _Tool.RelativePath) then
    _Tool.Path := getCurrentDir() + '\' + TxtFileName.Text;

  //if you just changed to a relative path, store it as full and mark it as relative
  if (FileExists(getCurrentDir() + '\' + TxtFileName.Text)) then
    begin
      _Tool.RelativePath := TxtFileName.Text;
      _Tool.Path  := getCurrentDir() + '\' + TxtFileName.Text;
    end;


  if not FileExists(TxtFileName.Text) then
  begin
    ModalResult := MrNone;
    MessageDlg(J_FILE_NOT_EXIST, mtError, [mbOK], 0);
    TxtFileName.SetFocus;
    exit;
  end;
  
  _Tool.HomePage := TxtHomepage.Text;
  _Tool.CmdLine := ChkSupportsParam.Checked;
  _Tool.Parameters := TxtSpecialParam.Text;
  _Tool.ReloadAfter := ChkReloadAfter.Checked;
  if CmbHotkey.ItemIndex > 0 then
    _Tool.Hotkey := CmbHotkey.Text
  else
    _Tool.Hotkey := '';

  if (ChkSupportsParam.Checked) and (TxtVariable.Text <> '') then
    if (Pos(' ', TxtVariable.Text) = 0 ) then
      _Tool.VarName := TxtVariable.Text
    else
    begin
      ModalResult := MrNone;
      MessageDlg(J_VAR_SPACES, mtError, [mbOK], 0);
      TxtVariable.SetFocus;
      exit;
    end;

  _Tool.CompressStrings.Clear;
  for i := 0 to ChkLstCompress.Count-1 do
      _Tool.CompressStrings.Values[ChkLstCompress.Items[i]] := boolToStr(ChkLstCompress.Checked[i]);

  //save media settings
  _Tool.ShowExeTab := ChkAddToolTab.Checked;
  _Tool.ExeImage := TxtToolImage.FileName;
  _Tool.ShowAddInfo := ChkShowAddInfo.Checked;
  _Tool.AdditionalInfo.Clear;
  _Tool.AdditionalInfo.AddStrings(memoToolInfo.Lines);
end;

{-----------------------------------------------------------------------------}

end.

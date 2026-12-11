{

This form is used when you want to add one single ROM to a folder.
I can't say I use this form very often, its often easier to just
drag and drop a single ROM in, but there is always a choice!

Uses the ROM class extensively.

Also saves the last directory that was used to add a ROM

}

unit fAddaRom;

interface

uses
  Windows, SysUtils, Classes, Controls, Forms, Dialogs,
  StdCtrls, Buttons, Mask, JvExMask, JvToolEdit, fjWinFontForm;

type
  TAddRomForm = class(TjWinFontForm)
    CmbEmu: TComboBox;
    lblPath: TLabel;
    lblEmu: TLabel;
    BtnOK: TButton;
    BtnCancel: TButton;
    ChkScanArchive: TCheckBox;
    TxtPath: TJvFilenameEdit;
    procedure TxtPathBeforeDialog(Sender: TObject; var AName: string;
      var AAction: Boolean);
    procedure BtnOKClick(Sender: TObject);
    procedure FormShow(Sender: TObject);

  private
    // created at runtime (CreateSystemControls), as in Scan for ROMs (F8)
    lblSystem : TLabel;
    CmbSystem : TComboBox;
    FilterGroup : TGroupBox;
    FilterList : TListBox;
    BtnAddFilter : TButton;
    BtnFilterMinus : TButton;
    procedure CreateSystemControls;
    procedure SetupFileExts(ForSys : String);
    procedure CmbSystemChange(Sender: TObject);
    procedure CmbEmuChange(Sender: TObject);
    procedure BtnAddFilterClick(Sender: TObject);
    procedure BtnFilterMinusClick(Sender: TObject);
    procedure TxtPathAfterDialog(Sender: TObject; var AName: string;
      var AAction: Boolean);
  public
  end;

implementation

uses fMain, uJUtilities, uRom, uROMList, Inifiles, JCLStrings, uEmuList, uQPConst,
  uJCompression, uQPMiscTypes, uQPCompObj, ujCompressResourceStrs, ujMiscResourceStrs,
  uEmuUtils;

{$R *.DFM}

{-----------------------------------------------------------------------------}

procedure TAddRomForm.BtnOKClick(Sender: TObject);
var
  NewROM : TQPROM;
  ini : TMemIniFile;
begin

  if fileexists(TxtPath.text) AND (CmbEmu.text <> '') then
  begin

    //save the selected path.
    Ini := TMemIniFile.Create(MainFrm.Settings.Paths.SettingsFile);
    Try
      Ini.WriteString('Scan','LastAddDir', extractfilepath(TxtPath.Text));
      if MainFrm.Settings.AllowWrite then
        Ini.UpdateFile;
    finally
      FreeAndNil(Ini);
    end;
    
    With MainFrm do
    Begin

      If (ChkScanArchive.Checked) then
      begin

        //the user wants to scan the archive.

        //check that it IS an archive
        if not uQPCompObj.Compression.SupportsFileName(TxtPath.Text, cmRead) then
        begin
          MessageDlg(COMP_FORMAT_UNSUPPORTED, mtError, [mbOK], 0);
          modalresult := mrNone;
          exit;
        end
        else
          RomList.AddFromArchive(TxtPath.Text, CmbEmu.Text, '', lmNone, False);

      end 
      else
      begin
        //just add the rom specified.
        ROMlist.Add(TQProm.create);

        NewROM := ROMlist.Last();

        NewROM.name := ChangeFileExt(ExtractFileName(TxtPath.text),'');
        NewROM.path := TxtPath.text;
        NewROM.emulator := CmbEmu.Text;

        ROMlist.SaveToFile();
      end;

      MainFrm.fillroms(MainFrm.GetSelectedTxt);

    end;

  end
  ELSE
  begin
    MessageDlg(J_ENTER_ALL_DATA, mtWarning, [mbOK], 0);
    modalresult := mrNone;
  end;
  
end;

{-----------------------------------------------------------------------------}

// System combo and file extension filter below the path, like in F8.
procedure TAddRomForm.CreateSystemControls;
var
  RowH, Delta : Integer;
begin
  if CmbSystem <> nil then
    Exit;

  RowH := CmbEmu.Height + (CmbEmu.Top - (ChkScanArchive.Top + ChkScanArchive.Height));

  // System row where the emulator row was, emulator one row lower
  lblSystem := TLabel.Create(Self);
  lblSystem.Parent := Self;
  lblSystem.Caption := 'System';
  lblSystem.Left := lblEmu.Left;
  lblSystem.Top := lblEmu.Top;

  CmbSystem := TComboBox.Create(Self);
  CmbSystem.Parent := Self;
  CmbSystem.Style := csDropDownList;
  CmbSystem.Left := CmbEmu.Left;
  CmbSystem.Top := CmbEmu.Top;
  CmbSystem.Width := CmbEmu.Width;
  CmbSystem.OnChange := CmbSystemChange;
  CmbSystem.TabOrder := CmbEmu.TabOrder;

  lblEmu.Top := lblEmu.Top + RowH;
  CmbEmu.Top := CmbEmu.Top + RowH;
  CmbEmu.OnChange := CmbEmuChange;

  // file extension filter
  FilterGroup := TGroupBox.Create(Self);
  FilterGroup.Parent := Self;
  FilterGroup.Caption := 'Filter';
  FilterGroup.Left := CmbEmu.Left;
  FilterGroup.Top := CmbEmu.Top + CmbEmu.Height + 12;
  FilterGroup.Width := 260;
  FilterGroup.Height := 140;

  FilterList := TListBox.Create(Self);
  FilterList.Parent := FilterGroup;
  FilterList.Left := 14;
  FilterList.Top := 24;
  FilterList.Width := 180;
  FilterList.Height := FilterGroup.Height - FilterList.Top - 12;

  BtnAddFilter := TButton.Create(Self);
  BtnAddFilter.Parent := FilterGroup;
  BtnAddFilter.Caption := '+';
  BtnAddFilter.Left := FilterList.Left + FilterList.Width + 10;
  BtnAddFilter.Top := FilterList.Top;
  BtnAddFilter.Width := 40;
  BtnAddFilter.Height := 30;
  BtnAddFilter.OnClick := BtnAddFilterClick;

  BtnFilterMinus := TButton.Create(Self);
  BtnFilterMinus.Parent := FilterGroup;
  BtnFilterMinus.Caption := '-';
  BtnFilterMinus.Left := BtnAddFilter.Left;
  BtnFilterMinus.Top := BtnAddFilter.Top + BtnAddFilter.Height + 6;
  BtnFilterMinus.Width := 40;
  BtnFilterMinus.Height := 30;
  BtnFilterMinus.OnClick := BtnFilterMinusClick;

  // OK / Cancel below the filter
  Delta := FilterGroup.Top + FilterGroup.Height + 12 - BtnOK.Top;
  if Delta > 0 then
  begin
    BtnOK.Top := BtnOK.Top + Delta;
    BtnCancel.Top := BtnCancel.Top + Delta;
    Self.ClientHeight := Self.ClientHeight + Delta;
  end;
end;

{-----------------------------------------------------------------------------}

// file extensions of a system (SystemFileExts.ini), as in F8; without a
// system only the archive types
procedure TAddRomForm.SetupFileExts(ForSys : String);
var
  Ini : TMemIniFile;
  Values : TStrings;
  i : Integer;
begin
  FilterList.Clear;
  if (ForSys = '') or AnsiSameText(ForSys, J_ALL) then
    FilterList.Items.Text := uQPCompObj.Compression.SupportedFileExts
  else
  begin
    Ini := TMemIniFile.Create(MainFrm.Settings.Paths.SysFileExtFile);
    Values := TStringList.Create;
    try
      if Ini.ReadBool(ForSys, 'addCompression', True) then
        FilterList.Items.Text := uQPCompObj.Compression.SupportedFileExts;
      if Ini.SectionExists(ForSys) then
        Ini.ReadSection(ForSys, Values);
      for i := 0 to Values.Count-1 do
        if not AnsiSameText(Values[i], 'addCompression') then
          FilterList.Items.Add(Ini.ReadString(ForSys, Values[i], ''));
    finally
      FreeAndNil(Values);
      FreeAndNil(Ini);
    end;
  end;
end;

{-----------------------------------------------------------------------------}

procedure TAddRomForm.CmbSystemChange(Sender: TObject);
begin
  CmbEmu.Items.Clear;
  if (CmbSystem.Text = '') or (CmbSystem.Text = J_ALL) then
    MainFrm.EmuList.EmusToStrings(CmbEmu.Items, cfAllEmus)
  else
    MainFrm.EmuList.EmusToStrings(CmbEmu.Items, cfEmuBySys, CmbSystem.Text);
  if CmbEmu.Items.Count > 0 then
    CmbEmu.ItemIndex := 0;
  SetupFileExts(CmbSystem.Text);
end;

procedure TAddRomForm.CmbEmuChange(Sender: TObject);
var
  Idx : Integer;
begin
  Idx := MainFrm.EmuList.IndexOfName(CmbEmu.Text);
  if Idx <> -1 then
    SetupFileExts(MainFrm.EmuList[Idx].System);
end;

procedure TAddRomForm.BtnAddFilterClick(Sender: TObject);
var
  Ext : String;
begin
  Ext := Trim(InputBox(QP_FOLOPTFRM_FILE_EXT, QP_FOLOPTFRM_FILE_EXT, ''));
  if Ext <> '' then
    FilterList.Items.Add(Ext);
end;

procedure TAddRomForm.BtnFilterMinusClick(Sender: TObject);
begin
  FilterList.DeleteSelected;
end;

{-----------------------------------------------------------------------------}

procedure TAddRomForm.FormShow(Sender: TObject);
var
  Ini : TMemIniFile;
begin
  CreateSystemControls;
  TxtPath.text := '';

  CmbSystem.Items.LoadFromFile(MainFrm.Settings.Paths.SystemsFile);
  CmbSystem.Items.Insert(0, J_ALL);
  CmbSystem.ItemIndex := 0;

  MainFrm.EmuList.EmusToStrings(CmbEmu.Items, cfAllEmus);
  CmbEmu.itemindex := 0;
  SetupFileExts('');
  TxtPath.OnAfterDialog := TxtPathAfterDialog;

  Ini := TMemIniFile.Create(MainFrm.Settings.Paths.SettingsFile);
  Try
    if Ini.ValueExists('Scan','LastDir') then
      TxtPath.InitialDir := Ini.ReadString('Scan','LastAddDir','')
    else
      TxtPath.InitialDir := '';
  finally
    FreeAndNil(Ini);
  end;
end;

// After choosing the file: the emulator from the folder name (or its parent)
// as in the Multi-Directory Scan, the recommended one of the system.
procedure TAddRomForm.TxtPathAfterDialog(Sender: TObject; var AName: string;
  var AAction: Boolean);
var
  Detector : TQPSystemDetector;
  Sys, Emu : String;
  Idx : Integer;
begin
  if not AAction then
    Exit;
  Detector := TQPSystemDetector.Create;
  try
    Sys := Detector.DetectFromDir(ExtractFilePath(AName));
    if Sys = '' then
      Exit;
    Idx := CmbSystem.Items.IndexOf(Sys);
    if Idx <> -1 then
    begin
      CmbSystem.ItemIndex := Idx;
      CmbSystemChange(CmbSystem);   // emulators and extensions of the system
    end;
    Emu := Detector.PickEmulator(Sys);
    if Emu = '' then
      Exit;
    Idx := CmbEmu.Items.IndexOf(Emu);
    if Idx <> -1 then
      CmbEmu.ItemIndex := Idx;
  finally
    FreeAndNil(Detector);
  end;
end;

{-----------------------------------------------------------------------------}

procedure TAddRomForm.TxtPathBeforeDialog(Sender: TObject; var AName: string;
  var AAction: Boolean);
var
  MyFilter : String;
  Tmp : String;
  Sys : String;
  i, EmuIdx : Integer;
begin
  // the extensions in the filter list (system or emulator, editable)
  Tmp := '';
  for i := 0 to FilterList.Items.Count-1 do
    if Trim(FilterList.Items[i]) <> '' then
      Tmp := Tmp + Trim(FilterList.Items[i]) + ';';
  if Tmp <> '' then
  begin
    TxtPath.Filter := 'Selected File Types|' + Tmp + '|All Files|*.*';
    Exit;
  end;

  EmuIdx := MainFrm.EmuList.IndexOfName(CmbEmu.Text);
  if (CmbEmu.Text <> '') and (EmuIdx <> -1) then
  begin
    Sys := MainFrm.EmuList[EmuIdx].System;
    Tmp := uEmuUtils.FileExtsForSystem(Sys);
    // plus "All Files": the emulator is chosen from the folder of the file
    // afterwards, so files of other systems must be selectable too
    MyFilter := Format('All Supported Formats|%s|All Files|*.*', [Tmp]);
  end
  else
    MyFilter := uQPCompObj.Compression.SupportedFileExtsForOpenDlg('', True);

  TxtPath.Filter := MyFilter;
end;

end.

unit uJCompressZip;

// Zip support for the compression framework (IJCompressible).
//
// Originally written against DelphiZip/ZipMaster 1.79 and its DelZip179.dll.
// Rewritten to use Delphi's built in System.Zip (TZipFile), so no external dll
// is needed and filenames work on Unicode Delphi.

interface

uses SysUtils, Classes, uJCompression, SyncObjs;

type

  TJZip = class(TInterfacedObject, IJCompressible)
  private
    ZipOne : TCriticalSection;
    _CompressMode : TJCompressMode;
    Function GetCurrentMode() : TJCompressMode;
    Function GetFullName() : String;
  public
    constructor Create;
    destructor Destroy;override;

    //interface functions
    procedure CompressDirectory(Directory : String; FileName : TFileName; Filter : TStrings);
    procedure CompressSingleFile(input, Output : TFileName);
    Procedure ListContentsOfFile(var Contents : TStrings; FileName : TFileName);
    procedure RenameContentToFile(FileName : TFileName);
    procedure RenameFileToContent(FileName : TFileName);
    procedure SupportedFileExts(var Exts : TStringList);
    Function  SupportsFileName(Input : TFileName; Operation : TJCompressMode) : Boolean; //based on full filename
    Procedure UnCompressFile(input : TFileName; OutputDir : String; Opt_Diff, Opt_Path, Opt_OW : boolean;
      var FilesUncompressed : TStringList; ExtractFilter : String = '*.*');
    Procedure UnCompressFileToStream(inZipFile : TFileName; FileInZip : String;
        var TheStream : TMemoryStream);
    Function  VerifyFile(input : TFileName) : Boolean;

    Property FullName : String read GetFullName;
  end;

implementation

uses System.Zip, System.IOUtils, System.Masks, System.Types,
     JCLStrings, uJFile, ujCompressResourceStrs;

{------------------------------------------------------------------------------}
{ helpers                                                                      }
{------------------------------------------------------------------------------}

// zip entries use '/', QuickPlay uses '\'.
function ToZipName(const Name : String) : String;
begin
  Result := StringReplace(Name, '\', '/', [rfReplaceAll]);
end;

function FromZipName(const Name : String) : String;
begin
  Result := StringReplace(Name, '/', '\', [rfReplaceAll]);
end;

// case insensitive lookup that ignores the type of path separator.
function FindEntry(Zip : TZipFile; const Name : String) : Integer;
var
  i : Integer;
  Wanted : String;
begin
  Result := -1;
  Wanted := ToZipName(Name);
  for i := 0 to Zip.FileCount-1 do
    if SameText(Zip.FileNames[i], Wanted) then
    begin
      Result := i;
      Exit;
    end;
end;

// opens an existing zip for adding, or creates a new one.
function OpenForWrite(const FileName : String) : TZipFile;
begin
  Result := TZipFile.Create;
  try
    if FileExists(FileName) then
      Result.Open(FileName, zmReadWrite)
    else
      Result.Open(FileName, zmWrite);
  except
    FreeAndNil(Result);
    raise;
  end;
end;

{------------------------------------------------------------------------------}
{ TJZip                                                                        }
{------------------------------------------------------------------------------}

constructor TJZip.Create();
begin
  inherited;
  ZipOne := TCriticalSection.Create;
  //System.Zip is part of the RTL, so reading and writing is always available.
  _CompressMode := cmFull;
end;

{------------------------------------------------------------------------------}

destructor TJZip.destroy();
begin
  FreeAndNil(ZipOne);
  inherited;
end;

{------------------------------------------------------------------------------}

Function TJZip.GetCurrentMode() : TJCompressMode;
begin
  Result := _CompressMode;
end;

{------------------------------------------------------------------------------}

Function TJZip.GetFullName() : String;
begin
  Result := 'Zip Files';
end;

{------------------------------------------------------------------------------}
{                   Public Routines                                            }
{------------------------------------------------------------------------------}

// adds all files below Directory that match one of the masks in Filter,
// keeping their path relative to Directory.
procedure TJZip.CompressDirectory(Directory : String; FileName : TFileName; Filter : TStrings);
var
  Zip : TZipFile;
  Files : TStringDynArray;
  Masks : TStringList;
  i, m : Integer;
  BaseDir, RelName, SubDir, FileMask : String;
begin
  BaseDir := IncludeTrailingPathDelimiter(Directory);
  Masks := TStringList.Create;
  try
    Masks.AddStrings(Filter);
    if Masks.Count = 0 then
      Masks.Add('*.*');

    ZipOne.Enter;
    try
      try
        Zip := OpenForWrite(FileName);
        try
          for m := 0 to Masks.Count-1 do
          begin
            //a mask may contain a sub folder ('data\*.*', as the backup uses):
            //search that folder with the file part of the mask.
            SubDir := BaseDir + ExtractFilePath(Masks[m]);
            if not DirectoryExists(SubDir) then
              continue;
            FileMask := ExtractFileName(Masks[m]);
            if FileMask = '' then
              FileMask := '*.*';
            Files := TDirectory.GetFiles(SubDir, FileMask, TSearchOption.soAllDirectories);
            for i := 0 to High(Files) do
            begin
              RelName := ToZipName(ExtractRelativePath(BaseDir, Files[i]));
              if FindEntry(Zip, RelName) = -1 then
                Zip.Add(Files[i], RelName);
            end;
          end;
        finally
          Zip.Free;
        end;
      except
        on E : Exception do
          raise EJCompressException.Create(COMP_WRITE_ERROR + ' - ' + E.Message);
      end;
    finally
      ZipOne.Leave;
    end;
  finally
    FreeAndNil(Masks);
  end;
end;

{------------------------------------------------------------------------------}

procedure TJZip.CompressSingleFile(input, Output : TFileName);
var
  Zip : TZipFile;
begin
  ZipOne.Enter;
  try
    try
      Zip := OpenForWrite(Output);
      try
        Zip.Add(input, ExtractFileName(input));
      finally
        Zip.Free;
      end;
    except
      on E : Exception do
        raise EJCompressException.Create(COMP_WRITE_ERROR + ' - ' + E.Message);
    end;
  finally
    ZipOne.Leave;
  end;
end;

{------------------------------------------------------------------------------}

Procedure TJZip.ListContentsOfFile(var Contents : TStrings; FileName : TFileName);
var
  Zip : TZipFile;
  i : Integer;
begin
  Contents.Clear;
  ZipOne.Enter;
  try
    Zip := TZipFile.Create;
    try
      try
        Zip.Open(FileName, zmRead);
      except
        //not a readable zip: report no contents, as the dll version did.
        Exit;
      end;
      for i := 0 to Zip.FileCount-1 do
        //skip folder entries
        if (Zip.FileNames[i] <> '') and (Zip.FileNames[i][Length(Zip.FileNames[i])] <> '/') then
          Contents.Add(FromZipName(Zip.FileNames[i]));
    finally
      Zip.Free;
    end;
  finally
    ZipOne.Leave;
  end;
end;

{------------------------------------------------------------------------------}

// renames the only file inside the zip so it matches the zip's own name
// (keeping the file's extension).  TZipFile can't rename in place, so the
// archive is rewritten.
procedure TJZip.RenameContentToFile(FileName : TFileName);
var
  Zip, NewZip : TZipFile;
  Data : TBytes;
  OldName, NewName, TmpFile : String;
begin
  ZipOne.Enter;
  try
    Zip := TZipFile.Create;
    try
      Zip.Open(FileName, zmRead);
      if Zip.FileCount <> 1 then
        raise EJCompressException.Create(COMP_MORE_THAN_ONE_FILE);

      OldName := FromZipName(Zip.FileNames[0]);
      NewName := ChangeFileExt(ExtractFileName(FileName), ExtractFileExt(OldName));

      if StrCompare(ChangeFileExt(OldName,''), ChangeFileExt(NewName,'')) = 0 then
        Exit; //already named correctly

      Zip.Read(0, Data);
      Zip.Close;
    finally
      Zip.Free;
    end;

    TmpFile := FileName + '.qptmp';
    NewZip := TZipFile.Create;
    try
      NewZip.Open(TmpFile, zmWrite);
      NewZip.Add(Data, ToZipName(NewName));
      NewZip.Close;
    finally
      NewZip.Free;
    end;

    if not DeleteFile(FileName) or not RenameFile(TmpFile, FileName) then
    begin
      DeleteFile(TmpFile);
      raise EJCompressException.Create('Error occurred in rename zip specification(s): ' + FileName);
    end;
  finally
    ZipOne.Leave;
  end;
end;

{------------------------------------------------------------------------------}

// renames the zip file after the only file inside it.
procedure TJZip.RenameFileToContent(FileName : TFileName);
var
  Zip : TZipFile;
  Name : String;
begin
  ZipOne.Enter;
  try
    Zip := TZipFile.Create;
    try
      Zip.Open(FileName, zmRead);
      if Zip.FileCount <> 1 then
        Raise EJCompressException.Create(COMP_MORE_THAN_ONE_FILE);
      Name := ExtractFileName(FromZipName(Zip.FileNames[0]));
    finally
      Zip.Free;
    end;
  finally
    ZipOne.Leave;
  end;

  Name := IncludeTrailingPathDelimiter(ExtractFilePath(FileName)) + ChangeFileExt(Name, '.zip');
  if not RenameFile(FileName, Name) then
    raise EJCompressException.Create('Error renaming file to' + Name);
end;

{------------------------------------------------------------------------------}

procedure TJZip.SupportedFileExts(var Exts : TStringList);
begin
  Exts.Add('*.zip');
end;

{------------------------------------------------------------------------------}

Function  TJZip.SupportsFileName(Input : TFileName; Operation : TJCompressMode) : Boolean; //based on full filename
begin
  try
    //we need to use the custom file extension function because the VCL one cant cope if the file does not exist.
    if (JCLStrings.StrCompare(ujFile.GetVirtualFileExtension(input), '.zip')=0) and
       (_CompressMode in [Operation, cmFull]) then
      Result := True
    else
      Result := False;
  except
    //if something goes wrong, return false - better safe than sorry
    Result := False;
  end;
end;

{------------------------------------------------------------------------------}

// Extracts the files matching ExtractFilter.
//  Opt_Diff : extract into a sub folder named after the zip
//  Opt_Path : keep the folder structure stored in the zip
//  Opt_OW   : overwrite existing files
// FilesUncompressed receives the full path of every file written.
Procedure TJZip.UnCompressFile(input : TFileName; OutputDir : String; Opt_Diff, Opt_Path, Opt_OW : boolean;
    var FilesUncompressed : TStringList; ExtractFilter : String = '*.*');
var
  Zip : TZipFile;
  BaseDir, EntryName, Target : String;
  Data : TBytes;
  i : Integer;
  Matches : Boolean;
begin
  FilesUncompressed.Clear;
  if ExtractFilter = '' then
    ExtractFilter := '*.*';

  if Opt_Diff then
    BaseDir := IncludeTrailingPathDelimiter(OutputDir) + ChangeFileExt(ExtractFileName(input), '')
  else
    BaseDir := OutputDir;
  BaseDir := IncludeTrailingPathDelimiter(BaseDir);
  ForceDirectories(BaseDir);

  ZipOne.Enter;
  try
    Zip := TZipFile.Create;
    try
      try
        Zip.Open(input, zmRead);
      except
        on E : Exception do
          Raise EJCompressException.Create(COMP_ARCHIVE_NOT_EXTRACTED + E.Message);
      end;

      for i := 0 to Zip.FileCount-1 do
      begin
        EntryName := FromZipName(Zip.FileNames[i]);
        if (EntryName = '') or (EntryName[Length(EntryName)] = '\') then
          continue; //folder entry

        //the filter can be a mask (*.ips) or an exact name, possibly with a path.
        Matches := MatchesMask(ExtractFileName(EntryName), ExtractFileName(ExtractFilter)) or
                   SameText(EntryName, FromZipName(ExtractFilter));
        if not Matches then
          continue;

        if Opt_Path then
          Target := BaseDir + EntryName
        else
          Target := BaseDir + ExtractFileName(EntryName);

        if FileExists(Target) and (not Opt_OW) then
          continue;

        try
          Zip.Read(i, Data);
          ForceDirectories(ExtractFilePath(Target));
          TFile.WriteAllBytes(Target, Data);
          FilesUncompressed.Add(Target);
        except
          on E : Exception do
            Raise EJCompressException.Create(COMP_ARCHIVE_NOT_EXTRACTED + E.Message);
        end;
      end;
    finally
      Zip.Free;
    end;
  finally
    ZipOne.Leave;
  end;
end;

{------------------------------------------------------------------------------}

Procedure TJZip.UnCompressFileToStream(inZipFile : TFileName; FileInZip : String;
        var TheStream : TMemoryStream);
var
  Zip : TZipFile;
  Data : TBytes;
  Index : Integer;
begin
  ZipOne.Enter;
  try
    Zip := TZipFile.Create;
    try
      try
        Zip.Open(inZipFile, zmRead);
      except
        Exit; //unreadable zip, leave the stream untouched (as before)
      end;

      Index := FindEntry(Zip, FileInZip);
      if Index = -1 then
        Exit;

      Zip.Read(Index, Data);
      if Length(Data) > 0 then
      begin
        TheStream.Clear;
        TheStream.WriteBuffer(Data[0], Length(Data));
        TheStream.Position := 0;
      end;
    finally
      Zip.Free;
    end;
  finally
    ZipOne.Leave;
  end;
end;

{------------------------------------------------------------------------------}

Function  TJZip.VerifyFile(input : TFileName) : Boolean;
begin
  Result := TZipFile.IsValid(input);
end;

end.

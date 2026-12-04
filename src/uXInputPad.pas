unit uXInputPad;

// Game controller support via XInput (Xbox and compatible pads).
//
// Polls up to four XInput controllers with a timer and reports button presses
// as TPadButton events.  Directions and triggers repeat while held, so long
// lists can be scrolled.  Input of all connected controllers is combined.
//
// The XInput dll is loaded dynamically (xinput1_4 on Windows 8+, then the
// older versions), so QuickPlay still runs if none is available.

interface

uses Windows, SysUtils, Classes, ExtCtrls;

type
  TPadButton = (pbUp, pbDown, pbLeft, pbRight,
                pbA, pbB, pbX, pbY,
                pbLB, pbRB, pbLT, pbRT,
                pbStart, pbBack);
  TPadButtons = set of TPadButton;

  TPadButtonEvent = procedure(Sender: TObject; Button: TPadButton) of object;

  TXInputPad = class(TObject)
  private
    FTimer : TTimer;
    FOnButton : TPadButtonEvent;
    FHeld : TPadButtons;
    FNextRepeat : array[TPadButton] of Cardinal;
    FConnected : array[0..3] of Boolean;
    FNextProbe : Cardinal;
    FInTick : Boolean;
    function ReadButtons() : TPadButtons;
    procedure Tick(Sender: TObject);
    function GetEnabled() : Boolean;
    procedure SetEnabled(Value : Boolean);
  public
    constructor Create;
    destructor Destroy; override;
    class function Available() : Boolean;
    property Enabled : Boolean read GetEnabled write SetEnabled;
    property OnButton : TPadButtonEvent read FOnButton write FOnButton;
  end;

implementation

const
  POLL_INTERVAL   = 30;   // ms between polls
  REPEAT_DELAY    = 400;  // ms before a held direction starts repeating
  REPEAT_INTERVAL = 90;   // ms between repeats
  PROBE_INTERVAL  = 2000; // ms between checks for newly connected pads
  STICK_THRESHOLD = 16000;
  TRIGGER_THRESHOLD = 128;

  XINPUT_GAMEPAD_DPAD_UP        = $0001;
  XINPUT_GAMEPAD_DPAD_DOWN      = $0002;
  XINPUT_GAMEPAD_DPAD_LEFT      = $0004;
  XINPUT_GAMEPAD_DPAD_RIGHT     = $0008;
  XINPUT_GAMEPAD_START          = $0010;
  XINPUT_GAMEPAD_BACK           = $0020;
  XINPUT_GAMEPAD_LEFT_SHOULDER  = $0100;
  XINPUT_GAMEPAD_RIGHT_SHOULDER = $0200;
  XINPUT_GAMEPAD_A              = $1000;
  XINPUT_GAMEPAD_B              = $2000;
  XINPUT_GAMEPAD_X              = $4000;
  XINPUT_GAMEPAD_Y              = $8000;

  REPEATING : TPadButtons = [pbUp, pbDown, pbLeft, pbRight, pbLT, pbRT];

type
  TXInputGamepad = record
    wButtons : Word;
    bLeftTrigger : Byte;
    bRightTrigger : Byte;
    sThumbLX : SmallInt;
    sThumbLY : SmallInt;
    sThumbRX : SmallInt;
    sThumbRY : SmallInt;
  end;

  TXInputState = record
    dwPacketNumber : DWORD;
    Gamepad : TXInputGamepad;
  end;

  TXInputGetState = function(dwUserIndex : DWORD; out State : TXInputState) : DWORD; stdcall;

var
  XInputDll : HMODULE = 0;
  XInputGetState : TXInputGetState = nil;
  XInputLoadTried : Boolean = False;

procedure LoadXInput();
const
  Dlls : array[0..2] of string = ('xinput1_4.dll', 'xinput1_3.dll', 'xinput9_1_0.dll');
var
  i : Integer;
begin
  if XInputLoadTried then
    Exit;
  XInputLoadTried := True;
  for i := Low(Dlls) to High(Dlls) do
  begin
    XInputDll := LoadLibrary(PChar(Dlls[i]));
    if XInputDll <> 0 then
    begin
      @XInputGetState := GetProcAddress(XInputDll, 'XInputGetState');
      if Assigned(XInputGetState) then
        Exit;
      FreeLibrary(XInputDll);
      XInputDll := 0;
    end;
  end;
end;

{-----------------------------------------------------------------------------}
{ TXInputPad                                                                  }
{-----------------------------------------------------------------------------}

constructor TXInputPad.Create;
begin
  inherited Create;
  LoadXInput();
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False;
  FTimer.Interval := POLL_INTERVAL;
  FTimer.OnTimer := Tick;
end;

{-----------------------------------------------------------------------------}

destructor TXInputPad.Destroy;
begin
  FreeAndNil(FTimer);
  inherited Destroy;
end;

{-----------------------------------------------------------------------------}

class function TXInputPad.Available() : Boolean;
begin
  LoadXInput();
  Result := Assigned(XInputGetState);
end;

{-----------------------------------------------------------------------------}

function TXInputPad.GetEnabled() : Boolean;
begin
  Result := FTimer.Enabled;
end;

{-----------------------------------------------------------------------------}

procedure TXInputPad.SetEnabled(Value : Boolean);
begin
  Value := Value and Available();
  if Value <> FTimer.Enabled then
  begin
    FHeld := [];
    FNextProbe := 0; //look for pads straight away
    FTimer.Enabled := Value;
  end;
end;

{-----------------------------------------------------------------------------}

// Combined state of all connected pads.  Asking XInput about empty slots is
// slow, so those are only checked every PROBE_INTERVAL ms.
function TXInputPad.ReadButtons() : TPadButtons;
var
  i : Integer;
  State : TXInputState;
  TickNow : Cardinal;
  Probe : Boolean;
begin
  Result := [];
  TickNow := GetTickCount;
  Probe := TickNow >= FNextProbe;
  if Probe then
    FNextProbe := TickNow + PROBE_INTERVAL;

  for i := 0 to 3 do
  begin
    if not (FConnected[i] or Probe) then
      continue;

    FillChar(State, SizeOf(State), 0);
    FConnected[i] := XInputGetState(i, State) = ERROR_SUCCESS;
    if not FConnected[i] then
      continue;

    with State.Gamepad do
    begin
      if (wButtons and XINPUT_GAMEPAD_DPAD_UP <> 0) or (sThumbLY > STICK_THRESHOLD) then
        Include(Result, pbUp);
      if (wButtons and XINPUT_GAMEPAD_DPAD_DOWN <> 0) or (sThumbLY < -STICK_THRESHOLD) then
        Include(Result, pbDown);
      if (wButtons and XINPUT_GAMEPAD_DPAD_LEFT <> 0) or (sThumbLX < -STICK_THRESHOLD) then
        Include(Result, pbLeft);
      if (wButtons and XINPUT_GAMEPAD_DPAD_RIGHT <> 0) or (sThumbLX > STICK_THRESHOLD) then
        Include(Result, pbRight);
      if wButtons and XINPUT_GAMEPAD_A <> 0 then Include(Result, pbA);
      if wButtons and XINPUT_GAMEPAD_B <> 0 then Include(Result, pbB);
      if wButtons and XINPUT_GAMEPAD_X <> 0 then Include(Result, pbX);
      if wButtons and XINPUT_GAMEPAD_Y <> 0 then Include(Result, pbY);
      if wButtons and XINPUT_GAMEPAD_LEFT_SHOULDER <> 0 then Include(Result, pbLB);
      if wButtons and XINPUT_GAMEPAD_RIGHT_SHOULDER <> 0 then Include(Result, pbRB);
      if wButtons and XINPUT_GAMEPAD_START <> 0 then Include(Result, pbStart);
      if wButtons and XINPUT_GAMEPAD_BACK <> 0 then Include(Result, pbBack);
      if bLeftTrigger > TRIGGER_THRESHOLD then Include(Result, pbLT);
      if bRightTrigger > TRIGGER_THRESHOLD then Include(Result, pbRT);
    end;
  end;
end;

{-----------------------------------------------------------------------------}

procedure TXInputPad.Tick(Sender: TObject);
var
  Pressed : TPadButtons;
  Button : TPadButton;
  TickNow : Cardinal;
begin
  //a handler may show a dialog or launch a game; don't poll again meanwhile.
  if FInTick or not Assigned(XInputGetState) then
    Exit;
  FInTick := True;
  try

  Pressed := ReadButtons();
  TickNow := GetTickCount;

  for Button := Low(TPadButton) to High(TPadButton) do
  begin
    if not (Button in Pressed) then
      continue;

    if not (Button in FHeld) then
    begin
      //newly pressed
      FNextRepeat[Button] := TickNow + REPEAT_DELAY;
      if Assigned(FOnButton) then
        FOnButton(Self, Button);
    end
    else if (Button in REPEATING) and (TickNow >= FNextRepeat[Button]) then
    begin
      //held down: repeat
      FNextRepeat[Button] := TickNow + REPEAT_INTERVAL;
      if Assigned(FOnButton) then
        FOnButton(Self, Button);
    end;
  end;

  FHeld := Pressed;

  finally
    FInTick := False;
  end;
end;

initialization

finalization
  if XInputDll <> 0 then
    FreeLibrary(XInputDll);

end.

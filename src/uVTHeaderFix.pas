unit uVTHeaderFix;

// Interposer for TVirtualStringTree.
//
// Current VirtualTreeView (JAM Software / TurboPack) handles a left mouse
// button press itself before the header sees it when DragMode = dmAutomatic.
// Part of the column resize/drag area of the header lies inside the tree's
// client area, so in trees with automatic drag and drop (ROM list, favourites,
// media panel tabs) column widths could hardly be changed and columns hardly be
// moved.  This gives the header the first go at the click, as the tree does
// itself when DragMode = dmManual.
//
// Use: add uVTHeaderFix to a form unit's uses clause AFTER VirtualTrees. The
// form's TVirtualStringTree fields then use this class, also when the form is
// loaded from its .dfm.

interface

uses Windows, Messages, Classes, Controls, VirtualTrees, VirtualTrees.Types, VirtualTrees.Header;

type
  TVirtualStringTree = class(VirtualTrees.TVirtualStringTree)
  protected
    procedure WndProc(var Message: TMessage); override;
  end;

implementation

type
  THeaderAccess = class(TVTHeader);

procedure TVirtualStringTree.WndProc(var Message: TMessage);
begin
  if ((Message.Msg = WM_LBUTTONDOWN) or (Message.Msg = WM_LBUTTONDBLCLK)) and
     (DragMode = dmAutomatic) and
     not (csDesigning in ComponentState) and
     Assigned(Header) and (hoVisible in Header.Options) then
  begin
    if THeaderAccess(Header).HandleMessage(Message) then
      Exit;
  end;

  inherited WndProc(Message);
end;

end.

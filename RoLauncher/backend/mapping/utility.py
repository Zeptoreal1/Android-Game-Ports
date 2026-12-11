from io import BytesIO
import time
import urllib.parse
import uuid
import os
import sys
from typing import Literal

import trio
import api
import mapping.auth
from pathlib import Path

IS_ANDROID = hasattr(sys, "getandroidapilevel")

if IS_ANDROID:
    from java import jclass
    RoBridge = jclass("io.rolauncher.android.RoBridge")
else:
    import psutil
    import webview
    import winshell
    from PIL import Image


def android_deep_link(place_id=None, follow_user_id=None, job_id=None, private_id=None, link_code=None):
    """Roblox app deep link for the same join requests the desktop
    PlaceLauncher URL makes, in the documented "direct to app" format
    (create.roblox.com/docs/production/promotion/deeplinking):
    roblox://placeId=..&gameInstanceId=..&accessCode=..&linkCode=..&userId=..
    The Android Roblox app joins with whatever account is signed in to it;
    it cannot take a launcher auth ticket."""
    q = lambda v: urllib.parse.quote(str(v), safe="")
    if follow_user_id:
        return f"roblox://userId={q(follow_user_id)}"
    if not place_id:
        return None
    params = [f"placeId={q(place_id)}"]
    if job_id:
        params.append(f"gameInstanceId={q(job_id)}")
    elif private_id:
        params.append(f"accessCode={q(private_id)}")
    elif link_code:
        params.append(f"linkCode={q(link_code)}")
    return "roblox://" + "&".join(params)


def _android_launch(uri: str) -> bool:
    status = str(RoBridge.launchRoblox(uri))
    if status.startswith("ok"):
        return True
    if status == "not_installed":
        raise RuntimeError(
            "The Roblox app isn't installed. Opening Google Play so you can install it.")
    raise RuntimeError(f"Couldn't open the Roblox app: {status.removeprefix('error:')}")


class Utility:
    def __init__(self, client: api.Client, auth_client):
        self.client = client
        self.auth_client: mapping.auth.Auth = auth_client()

    def launch_roblox(self, launch_mode: Literal["Play", "Edit"], ticket: str = None, place_id: int = None, follow_user_id: int = None, job_id: str = None, private_id: str = None, link_code: str = None) -> str:
        """
        Generates a Roblox URI for launching the Roblox Player or Studio.
        """
        if IS_ANDROID:
            if launch_mode != "Play":
                raise ValueError("Only Play is supported on Android")
            uri = android_deep_link(place_id, follow_user_id, job_id, private_id, link_code)
            if uri is None:
                raise ValueError("Nothing to join: no place, server or user was given")
            print("Roblox deep link:", uri, flush=True)
            return _android_launch(uri)

        timestamp = str(int(time.time() * 1000))  # time in milliseconds
        base_uri = "roblox-player:1"
        attempt_id = str(uuid.uuid4())
        ticket = self.auth_client.get_authentication_ticket() if ticket is None else ticket
        print("Creating Roblox URI with params:", {
            "launch_mode": launch_mode,
            "place_id": place_id,
            "follow_user_id": follow_user_id,
            "job_id": job_id,
            "private_id": private_id
        })

        place_launcher_url = "https://www.roblox.com/Game/PlaceLauncher.ashx"

        if launch_mode == "Play":

            # Build the placeLauncherURL query string
            if follow_user_id:
                place_launcher_url += (
                    f"?request=RequestFollowUser&userId={follow_user_id}"
                    f"&joinAttemptOrigin=JoinUser+joinAttemptId:{attempt_id}"
                )
            elif job_id and place_id:
                place_launcher_url += (
                    f"?request=RequestGameJob&placeId={place_id}"
                    f"&gameId={job_id}"
                    f"&joinAttemptOrigin=publicServerListJoin+joinAttemptId:{attempt_id}"
                )
            elif private_id and place_id:
                # Note: Spelling matches original JS 'pirvateId'
                place_launcher_url += (
                    f"?request=RequestPrivateGame&placeId={place_id}"
                    f"&accessCode={private_id}"
                    f"&joinAttemptOrigin=privateServerListJoin+joinAttemptId:{attempt_id}"
                )
            elif link_code and place_id:
                place_launcher_url += (
                    f"?request=RequestPrivateGame&placeId={place_id}"
                    f"&linkCode={link_code}"
                    f"&joinAttemptOrigin=privateServerLinkJoin+joinAttemptId:{attempt_id}"
                )
            elif place_id:
                place_launcher_url += (
                    f"?request=RequestGame&placeId={place_id}"
                    f"&joinAttemptOrigin=PlayButton+joinAttemptId:{attempt_id}"
                )
            else:
                # Handle case where no specific parameters are provided for Play
                # This branch is implicit in the original JS but good to have
                print("Insufficient parameters for 'Play' mode")
                return False
                # raise ValueError("Insufficient parameters for 'Play' mode.")

            encoded_url = urllib.parse.quote(place_launcher_url)

            if not ticket:
                print("Failed to get authentication ticket")
                return False
                # raise Exception("Failed to get authentication ticket")

            final_uri = (
                f"{base_uri}+launchmode:play+launchtime:{timestamp}+"
                f"gameinfo:{ticket}+placelauncherurl:{encoded_url}"
            )
            print("Final Roblox URI:", final_uri, flush=True)
            os.startfile(final_uri)

            # Wait for RobloxPlayerBeta.exe to start
            timeout = 5  # seconds
            start_time = time.time()
            while time.time() - start_time < timeout:
                for proc in psutil.process_iter(['name']):
                    if proc.info['name'] == 'RobloxPlayerBeta.exe':
                        for window in webview.windows:
                            window.destroy()
                        return True
                time.sleep(0.5)
            return False

        # elif launch_mode == "Edit":

        #     # This part requires access to the UserStore structure.
        #     # We assume MockUserStore.get_current_user() is the equivalent of UserStore.user[0]()
        #     user = UserStore.get_current_user()
        #     user_id = user.id if user else 0

        #     # Check for 'universeId' which is guaranteed by the EditParams type
        #     if 'universeId' in props:
        #         return (
        #             f"{base_uri}launchmode:edit+task:EditPlace+"
        #             f"placeId:{props['placeId']}+universeId:{props['universeId']}+"
        #             f"userId:{user_id}"
        #         )

        raise ValueError("Invalid parameters for CreateRobloxURI")

    def open_share_link(self, url: str) -> bool:
        """Hands a roblox.com/share link to the Roblox app, which checks the
        invite and the signed-in account's access itself."""
        if not str(url).startswith("https://www.roblox.com/share"):
            raise ValueError("Not a Roblox share link")
        if IS_ANDROID:
            status = str(RoBridge.openShareLink(url))
            if status.startswith("ok"):
                return True
            raise RuntimeError(f"Couldn't open the share link: {status.removeprefix('error:')}")
        import webbrowser
        return webbrowser.open(url)

    def get_client_info(self) -> dict:
        """Installed Roblox client (Android: com.roblox.client package)."""
        if IS_ANDROID:
            import json
            return json.loads(str(RoBridge.robloxClientInfo()))
        return {"platform": "windows"}

    def launch_roblox_with_id(self, launch_mode: Literal["Play", "Edit"], account_id: int, place_id: int = None, follow_user_id: int = None, job_id: str = None, private_id: str = None) -> str:
        if IS_ANDROID:
            # No ticket on Android: the Roblox app uses its own sign-in.
            return self.launch_roblox(launch_mode=launch_mode, place_id=place_id,
                                      follow_user_id=follow_user_id, job_id=job_id,
                                      private_id=private_id)
        account = self.auth_client.get_account(account_id)
        ticket = self.auth_client.get_authentication_ticket_from_token(
            account['cookie'])
        return self.launch_roblox(
            launch_mode=launch_mode,
            ticket=ticket,
            place_id=place_id,
            follow_user_id=follow_user_id,
            job_id=job_id,
            private_id=private_id
        )

    def create_shortcut(self, game_name: str, place_id: int, account_name: str, account_id: int, image_url: str):
        print(
            f"Creating shortcut for account ID {account_id} with place ID {place_id}...,{image_url}")

        if IS_ANDROID:
            async def pin():
                icon = None
                try:
                    response = await self.client.requests.get(url=image_url)
                    response.raise_for_status()
                    icon = response.content
                except Exception as e:
                    print(f"Shortcut icon download failed: {e}", flush=True)
                return bool(RoBridge.pinShortcut(
                    f"{game_name} - {account_name}", int(place_id), int(account_id), icon))
            return trio.run(pin)

        async def create():
            icon_sizes = [(16, 16), (32, 32), (48, 48), (64, 64), (128, 128)]
            local_app_data = Path(os.getenv('LOCALAPPDATA'))
            img_path = local_app_data / 'RoLauncher' / \
                'game_icons' / f"{game_name}.ico"
            img_path.parent.mkdir(parents=True, exist_ok=True)

            if not img_path.exists():
                try:
                    response = await self.client.requests.get(url=image_url)
                    response.raise_for_status()

                    image_data = BytesIO(response.content)
                    img = Image.open(image_data)

                    if img.mode not in ('RGB', 'RGBA'):
                        img = img.convert('RGBA')

                    img.save(str(img_path), format='ICO', sizes=icon_sizes)

                except Exception:
                    return False

            desktop = winshell.desktop()
            path = os.path.join(desktop, f"{game_name} - {account_name}.lnk")
            with winshell.Shortcut(path) as link:
                link.path = os.path.join(os.getcwd(), "RoLauncher.exe")
                link.arguments = f'--cli --account-id {account_id} --mode Play --place-id {place_id}'
                link.description = f"Launch {game_name} with {account_name} account on Roblox"
                link.icon_location = (str(img_path), 0)

            return True

        return trio.run(create)

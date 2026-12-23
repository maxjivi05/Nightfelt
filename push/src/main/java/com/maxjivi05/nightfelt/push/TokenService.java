package com.maxjivi05.nightfelt.push;

import com.google.firebase.messaging.FirebaseMessagingService;

public class TokenService extends FirebaseMessagingService {
	@Override
	public void onNewToken(String token) {
		InvitePush.renewed(token);
	}
}
